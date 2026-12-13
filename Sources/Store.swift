import Foundation

struct Note: Decodable {
    let pitch: Int
    let start: String
    let duration: String
    var begin: Double { Note.value(start) }
    var end: Double { Note.value(start) + Note.value(duration) }

    static func value(_ text: String) -> Double {
        let parts: [Double] = text.split(separator: "/").compactMap { Double($0) }
        if parts.count == 2 && parts[1] != 0 { return parts[0] / parts[1] }
        return parts.first ?? 0
    }
}

struct Score: Decodable {
    let tempo_bpm: Double
    let notes: [Note]
}

/// Ein Stück: PDF und/oder erkannte Noten mit gleichem Dateinamen.
struct Piece: Identifiable {
    let name: String
    var pdf: URL?
    var json: URL?
    var id: String { name }

    func score() -> Score? {
        guard let url = json, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Score.self, from: data)
    }
}

enum Store {
    static var folder: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    static func load() -> [Piece] {
        let files: [URL] = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var pieces: [String: Piece] = [:]
        for url in files {
            let file: String = url.lastPathComponent
            let isScore: Bool = file.hasSuffix(".score.json")
            let isPDF: Bool = url.pathExtension.lowercased() == "pdf"
            if !isScore && !isPDF { continue }
            let name: String = isScore ? String(file.dropLast(".score.json".count)) : url.deletingPathExtension().lastPathComponent
            var piece: Piece = pieces[name] ?? Piece(name: name)
            if isScore { piece.json = url } else { piece.pdf = url }
            pieces[name] = piece
        }
        return pieces.values.sorted { $0.name < $1.name }
    }

    static func add(_ source: URL) {
        let access: Bool = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: source) else { return }
        try? data.write(to: folder.appendingPathComponent(source.lastPathComponent), options: .atomic)
    }

    /// Nichts wird endgültig gelöscht: Dateien wandern in den Ordner "Papierkorb".
    static func remove(_ piece: Piece) {
        let bin: URL = folder.appendingPathComponent("Papierkorb")
        try? FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for url in [piece.pdf, piece.json].compactMap({ $0 }) {
            let target: URL = bin.appendingPathComponent(UUID().uuidString + "-" + url.lastPathComponent)
            try? FileManager.default.moveItem(at: url, to: target)
        }
    }
}
