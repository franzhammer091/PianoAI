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
    @AppStorage("owner") private var owner: String = ""
    @AppStorage("jobs") private var jobs: String = ""   // Zeilen: Auftrag|Name
    @State private var token: String = Secret.load()
    @State private var tempo: String = "80"
    @State private var connectionOpen = Secret.load().isEmpty
    @State private var scanning = false
    @State private var picking = false
    @State private var status: String = ""
    private let timer = Timer.publish(every: 20, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                DisclosureGroup("GitHub-Verbindung", isExpanded: $connectionOpen) {
                    TextField("GitHub-Benutzername", text: $owner).autocorrectionDisabled().textInputAutocapitalization(.never)
                    SecureField("Schlüssel (Token)", text: $token).onChange(of: token) { Secret.save(token) }
                }
                if owner.isEmpty || token.isEmpty {
                    Label("Verbinde zuerst dein PianoScan-Repository.", systemImage: "link")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section("Neue Noten") {
                HStack { Text("Tempo laut Notenblatt"); TextField("80", text: $tempo).keyboardType(.numberPad).multilineTextAlignment(.trailing) }
                Button {
                    Task { await openCamera() }
                } label: {
                    Label("Noten mit Kamera scannen", systemImage: "doc.viewfinder")
                }
                .disabled(owner.isEmpty || token.isEmpty)
                Text("Du kannst mehrere Seiten aufnehmen. Beim Speichern wird die PDF in deiner Bibliothek abgelegt und an dein GitHub-Repository PianoScan gesendet.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("PDF wählen und einlesen", systemImage: "doc.badge.plus") { picking = true }.disabled(owner.isEmpty || token.isEmpty)
            }
            Section("Status") {
                Label(status.isEmpty ? "Bereit." : status, systemImage: jobs.isEmpty ? "info.circle" : "clock")
                ForEach(jobs.split(separator: "\n").map(String.init), id: \.self) { line in
                    Label(String(line.split(separator: "|").last ?? ""), systemImage: "hourglass")
                }
            }
        }
        .fullScreenCover(isPresented: $scanning) {
            SheetScanner { result in
                scanning = false
                switch result {
                case .success(let url):
                    Task { await upload(url) }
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
                Store.add(url)
                Task { await upload(url) }
            }
        }
        .onReceive(timer) { _ in Task { await check() } }
        .onAppear { Task { await check() } }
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

    private func request(_ path: String) -> URLRequest {
        let safe: String = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        var r = URLRequest(url: URL(string: "https://api.github.com/repos/\(owner)/PianoScan/contents/\(safe)")!)
        r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        r.setValue("application/vnd.github.raw+json", forHTTPHeaderField: "Accept")
        r.cachePolicy = .reloadIgnoringLocalCacheData
        return r
    }

    private func upload(_ url: URL) async {
        let name: String = url.deletingPathExtension().lastPathComponent
        guard let data = try? Data(contentsOf: Store.folder.appendingPathComponent(url.lastPathComponent)) else {
            status = "PDF konnte nicht gelesen werden."
            return
        }
        let job: String = String(Int(Date().timeIntervalSince1970))
        var r = request("in/\(job)__\(Int(tempo) ?? 80)__\(name).pdf")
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

    private func check() async {
        for line in jobs.split(separator: "\n").map(String.init) {
            let parts: [String] = line.split(separator: "|", maxSplits: 1).map(String.init)
            if parts.count != 2 { continue }
            if let data = await fetch("out/\(parts[0]).score.json") {
                try? data.write(to: Store.folder.appendingPathComponent(parts[1] + ".score.json"))
                status = "\(parts[1]) ist fertig und in der Bibliothek."
                remove(line)
            } else if await fetch("out/\(parts[0]).err") != nil {
                status = "\(parts[1]) konnte nicht eingelesen werden."
                remove(line)
            }
        }
    }

    private func fetch(_ path: String) async -> Data? {
        guard let (data, response) = try? await URLSession.shared.data(for: request(path)) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode == 200 ? data : nil
    }

    private func remove(_ line: String) {
        jobs = jobs.split(separator: "\n").map(String.init).filter { $0 != line }.joined(separator: "\n")
    }
}
