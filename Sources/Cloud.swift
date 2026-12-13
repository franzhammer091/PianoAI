import SwiftUI
import Security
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
    @State private var picking = false
    @State private var status: String = ""
    private let timer = Timer.publish(every: 20, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section("Verbindung (einmalig)") {
                TextField("GitHub-Benutzername", text: $owner).autocorrectionDisabled().textInputAutocapitalization(.never)
                SecureField("Schlüssel (Token)", text: $token).onChange(of: token) { Secret.save(token) }
            }
            Section("Neue Noten") {
                HStack { Text("Tempo laut Notenblatt"); TextField("80", text: $tempo).keyboardType(.numberPad).multilineTextAlignment(.trailing) }
                Button("PDF wählen und einlesen") { picking = true }.disabled(owner.isEmpty || token.isEmpty)
            }
            Section("Status") {
                Text(status.isEmpty ? "Bereit." : status)
                ForEach(jobs.split(separator: "\n").map(String.init), id: \.self) { line in
                    Label(String(line.split(separator: "|").last ?? ""), systemImage: "hourglass")
                }
            }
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
