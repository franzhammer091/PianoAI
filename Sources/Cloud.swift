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
                    Button {
                        Task { await openCamera() }
                    } label: {
                        Label("Noten mit Kamera scannen", systemImage: "doc.viewfinder")
                    }
                    .disabled(!cloud.connected)
                    Text("Du kannst mehrere Seiten aufnehmen. Beim Speichern wird die PDF in deiner Bibliothek abgelegt und an dein GitHub-Repository PianoScan gesendet.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("PDF wählen und einlesen", systemImage: "doc.badge.plus") { picking = true }.disabled(!cloud.connected)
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
                    submit(url)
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
                submit(url)
            }
        }
    }

    private func submit(_ url: URL) {
        let bpm = max(1, min(400, Int(tempo) ?? 80))
        dismiss()
        Task { await cloud.upload(url, bpm: bpm) }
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

    var connected: Bool {
        owner.range(of: "^[A-Za-z0-9-]{1,39}$", options: .regularExpression) != nil && !token.isEmpty
    }
    var pending: [String] {
        jobs.split(separator: "\n").map { String($0.split(separator: "|", maxSplits: 1).last ?? "") }
    }
    var banner: String? {
        if let name = uploading.values.first { return "Hochladen · " + name }
        guard let name = pending.first else { return nil }
        return pending.count == 1 ? "Noten werden erkannt · " + name : "\(pending.count) Stücke werden eingelesen"
    }

    private func request(_ path: String) -> URLRequest {
        let safe: String = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        var r = URLRequest(url: URL(string: "https://api.github.com/repos/\(owner)/PianoScan/contents/\(safe)")!)
        r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        r.setValue("application/vnd.github.raw+json", forHTTPHeaderField: "Accept")
        r.cachePolicy = .reloadIgnoringLocalCacheData
        return r
    }

    func upload(_ url: URL, bpm: Int) async {
        guard connected else { status = "GitHub-Verbindung prüfen."; return }
        revision += 1
        let name: String = url.deletingPathExtension().lastPathComponent
        guard let data = try? Data(contentsOf: Store.folder.appendingPathComponent(url.lastPathComponent)) else {
            status = "PDF konnte nicht gelesen werden."
            return
        }
        let job = UUID().uuidString
        uploading[job] = name
        defer { uploading[job] = nil }
        var r = request("in/\(job)__\(bpm)__\(name).pdf")
        r.httpMethod = "PUT"
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["message": "Neue Noten", "content": data.base64EncodedString()])
        status = "Wird hochgeladen ..."
        let code: Int = ((try? await URLSession.shared.data(for: r))?.1 as? HTTPURLResponse)?.statusCode ?? 0
        if code == 201 {
            jobs += (jobs.isEmpty ? "" : "\n") + job + "|" + name
            status = "Wird eingelesen. Das dauert einige Minuten."
        } else {
            status = "Hochladen fehlgeschlagen (Code \(code)). Name und Schlüssel prüfen."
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
        guard connected else { return nil }
        guard let (data, response) = try? await URLSession.shared.data(for: request(path)) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode == 200 ? data : nil
    }

    private func remove(_ line: String) {
        jobs = jobs.split(separator: "\n").map(String.init).filter { $0 != line }.joined(separator: "\n")
    }
}
