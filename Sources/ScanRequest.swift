import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct ScanRequest {
    let owner: String
    let token: String

    init?(owner: String, token: String) {
        let user = owner.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard user.range(of: "^[A-Za-z0-9-]{1,39}$", options: .regularExpression) != nil,
              !key.isEmpty, key.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        self.owner = user
        self.token = key
    }

    func request(_ path: String) -> URLRequest {
        let url = URL(string: "https://api.github.com")!
            .appendingPathComponent("repos/\(owner)/PianoScan/contents")
            .appendingPathComponent(path)
        var r = URLRequest(url: url)
        r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        r.setValue("application/vnd.github.raw+json", forHTTPHeaderField: "Accept")
        r.cachePolicy = .reloadIgnoringLocalCacheData
        return r
    }

    func upload(job: String, name: String, bpm: Int, pdf: Data) throws -> URLRequest {
        let title = name.utf8.count <= 180 ? name : "Noten"
        var r = request("in/\(job)__\(bpm)__\(title).pdf")
        r.httpMethod = "PUT"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["message": "Neue Noten", "content": pdf.base64EncodedString()])
        return r
    }

    static func problem(_ code: Int) -> String {
        switch code {
        case 401: return "GitHub lehnt den Token ab. Prüfe ihn in den Einstellungen."
        case 403: return "GitHub verweigert den Upload. Prüfe Schreibrechte für Contents in PianoScan und das API-Limit."
        case 404: return "PianoScan ist nicht erreichbar. Prüfe Benutzername und Repository-Zugriff des Tokens."
        case 409: return "Gleichzeitige Änderung in PianoScan. Bitte erneut versuchen."
        case 413: return "Die PDF ist zu groß. Teile sie in kleinere Dateien."
        case 422: return "GitHub konnte die Datei nicht speichern. Prüfe Dateiname und Größe."
        default: return "GitHub-Fehler \(code). Bitte erneut versuchen."
        }
    }
}
