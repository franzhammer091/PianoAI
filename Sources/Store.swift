import Foundation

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

extension Store {
    static func importFile(_ url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        switch url.pathExtension.lowercased() {
        case "mid", "midi":
            var reader = MIDIFile(data)
            let score = try reader.decode()
            let base = url.deletingPathExtension().lastPathComponent
            var name = base
            var index = 1
            while FileManager.default.fileExists(atPath: folder.appendingPathComponent(name + ".score.json").path) {
                index += 1
                name = "\(base) (\(index))"
            }
            try JSONEncoder().encode(score).write(to: folder.appendingPathComponent(name + ".score.json"), options: .atomic)
        case "json":
            _ = try JSONDecoder().decode(Score.self, from: data)
            let name = url.lastPathComponent.hasSuffix(".score.json") ? url.lastPathComponent :
                url.deletingPathExtension().lastPathComponent + ".score.json"
            try data.write(to: folder.appendingPathComponent(name), options: .atomic)
        default:
            try data.write(to: folder.appendingPathComponent(url.lastPathComponent), options: .atomic)
        }
    }
}
