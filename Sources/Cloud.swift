import SwiftUI
import Security
import VisionKit
import AVFoundation
import UniformTypeIdentifiers

/// Der GitHub-Schlüssel liegt im Schlüsselbund des iPads.
enum Secret {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: "github-token"]
    }
    static func load() -> String {
        var q = query
        q[kSecReturnData as String] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    static func save(_ value: String) {
        SecItemDelete(query as CFDictionary)
        var q = query
        q[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(q as CFDictionary, nil)
    }
}

struct ScanView: View {
    var files: [URL] = []
    @EnvironmentObject private var cloud: ScanService
    @Environment(\.dismiss) private var dismiss
    @State private var tempo = "80"
    @State private var scanning = false
    @State private var picking = false
    @State private var status = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Neue Noten") {
                    HStack { Text("Tempo laut Notenblatt"); TextField("80", text: $tempo).keyboardType(.numberPad).multilineTextAlignment(.trailing) }
                    if files.isEmpty {
                        Button("Mit Kamera scannen und senden", systemImage: "doc.viewfinder") {
                            Task { await openCamera() }
                        }.disabled(!cloud.connected)
                        Button("PDF auswählen und senden", systemImage: "doc.badge.plus") { picking = true }
                            .disabled(!cloud.connected)
                        Text("Die PDF wird in der Bibliothek gespeichert und zur Erkennung an dein GitHub-Repository PianoScan gesendet.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        ForEach(files, id: \.self) { url in
                            Label(url.lastPathComponent, systemImage: "doc")
                        }
                        Button("An PianoScan senden", systemImage: "icloud.and.arrow.up") {
                            submit(files)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!cloud.connected)
                        Button("Nur lokal behalten") { dismiss() }
                    }
                }
                if !cloud.connected {
                    Text("Richte zuerst die GitHub-Verbindung unter Einstellungen ein.")
                }
                if !status.isEmpty { Text(status).foregroundStyle(.red) }
            }
            .navigationTitle("Noten einlesen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Schließen") { dismiss() } }
        }
        .fullScreenCover(isPresented: $scanning) {
            SheetScanner { result in
                scanning = false
                switch result {
                case .success(let url):
                    submit([url])
                case .failure(let error):
                    status = "Scan fehlgeschlagen: " + error.localizedDescription
                case nil:
                    status = "Scan abgebrochen."
                }
            }
            .ignoresSafeArea()
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.pdf]) { result in
            if case .success(let url) = result {
                do { try Store.importFile(url) } catch { status = error.localizedDescription; return }
                submit([url])
            }
        }
    }

    private func submit(_ urls: [URL]) {
        let bpm = max(1, min(400, Int(tempo) ?? 80))
        dismiss()
        cloud.enqueue(urls, bpm: bpm)
    }

    @MainActor
    private func openCamera() async {
        guard VNDocumentCameraViewController.isSupported else {
            status = "Dieses Gerät unterstützt den Dokumentenscanner nicht."
            return
        }
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            status = "Bitte erlaube den Kamerazugriff in den Einstellungen unter Apps → Piano AI → Kamera."
            return
        }
        scanning = true
    }

}

@MainActor
final class ScanService: ObservableObject {
    @Published var owner = UserDefaults.standard.string(forKey: "owner") ?? "" {
        didSet { UserDefaults.standard.set(owner, forKey: "owner") }
    }
    @Published var token = Secret.load() {
        didSet { Secret.save(token) }
    }
    @Published private(set) var jobs = UserDefaults.standard.string(forKey: "jobs") ?? "" {
        didSet { UserDefaults.standard.set(jobs, forKey: "jobs") }
    }
    @Published private(set) var status = "Bereit."
    @Published private(set) var uploading = [String: String]()
    @Published private(set) var revision = 0
    private var checking = false

    @Published var failures = [String]()
    private var queue = [(URL, Int)]()
    private var sending = false
    private var client: ScanRequest? { ScanRequest(owner: owner, token: token) }
    var connected: Bool { client != nil }

    func enqueue(_ urls: [URL], bpm: Int) {
        for url in urls {
            let local = Store.folder.appendingPathComponent(url.lastPathComponent)
            let name = local.deletingPathExtension().lastPathComponent
            if !pending.contains(name) && !uploading.values.contains(name) && !queue.contains(where: { $0.0 == local }) {
                queue.append((local, bpm))
            }
        }
        guard !sending else { return }
        sending = true
        Task {
            defer { sending = false }
            while !queue.isEmpty {
                let (url, tempo) = queue.removeFirst()
                await upload(url, bpm: tempo)
            }
        }
    }

    var pending: [String] {
        jobs.split(separator: "\n").map { String($0.split(separator: "|", maxSplits: 1).last ?? "") }
    }
    var banner: String? {
        if let name = uploading.values.first { return "Hochladen · " + name }
        guard let name = pending.first else { return nil }
        return pending.count == 1 ? "Noten werden erkannt · " + name : "\(pending.count) Stücke werden eingelesen"
    }

    private func upload(_ url: URL, bpm: Int) async {
        revision += 1
        let name = url.deletingPathExtension().lastPathComponent
        func fail(_ message: String) {
            status = name + " · " + message
            failures.append(status)
        }
        guard let client else { fail("GitHub-Verbindung prüfen."); return }
        guard !name.contains("\n") else { fail("Bitte entferne Zeilenumbrüche aus dem Dateinamen."); return }
        let job = UUID().uuidString
        uploading[job] = name
        defer { uploading[job] = nil }
        status = "Wird hochgeladen …"
        do {
            let data = try Data(contentsOf: url)
            guard !data.isEmpty else { fail("Die PDF ist leer."); return }
            let request = try client.upload(job: job, name: name, bpm: bpm, pdf: data)
            let (_, response) = try await URLSession.shared.data(for: request)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 201 else { fail(ScanRequest.problem(code)); return }
            jobs += (jobs.isEmpty ? "" : "\n") + job + "|" + name
            status = "PianoScan hat die PDF erhalten. Die Erkennung dauert einige Minuten."
        } catch {
            fail(error.localizedDescription)
        }
    }

    func check() async {
        guard connected, !checking else { return }
        checking = true
        defer { checking = false }
        for line in jobs.split(separator: "\n").map(String.init) {
            let parts: [String] = line.split(separator: "|", maxSplits: 1).map(String.init)
            guard connected else { return }
            if parts.count != 2 { continue }
            if let data = await fetch("out/\(parts[0]).score.json") {
                do {
                    _ = try JSONDecoder().decode(Score.self, from: data)
                    try data.write(to: Store.folder.appendingPathComponent(parts[1] + ".score.json"), options: .atomic)
                    revision += 1
                } catch {
                    status = "Speichern fehlgeschlagen: " + error.localizedDescription
                    continue
                }
                status = "\(parts[1]) ist fertig und in der Bibliothek."
                remove(line)
            } else if await fetch("out/\(parts[0]).err") != nil {
                status = "\(parts[1]) konnte nicht eingelesen werden."
                remove(line)
            }
        }
    }

    private func fetch(_ path: String) async -> Data? {
        guard let client else { return nil }
        guard let (data, response) = try? await URLSession.shared.data(for: client.request(path)) else {
            status = "Ergebnis konnte nicht abgerufen werden. Verbindung prüfen."
            return nil
        }
        if let code = (response as? HTTPURLResponse)?.statusCode, code == 401 || code == 403 {
            status = ScanRequest.problem(code)
        }
        return (response as? HTTPURLResponse)?.statusCode == 200 ? data : nil
    }

    private func remove(_ line: String) {
        jobs = jobs.split(separator: "\n").map(String.init).filter { $0 != line }.joined(separator: "\n")
    }
}
