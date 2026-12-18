import Foundation

struct Note: Codable {
    let pitch: Int
    let start: String
    let duration: String
    var id: String? = nil
    var measure: Int? = nil
    var hand: String? = nil
    var begin: Double { Note.value(start) }
    var end: Double { Note.value(start) + Note.value(duration) }

    static func value(_ text: String) -> Double {
        let parts: [Double] = text.split(separator: "/").compactMap { Double($0) }
        if parts.count == 2 && parts[1] != 0 { return parts[0] / parts[1] }
        return parts.first ?? 0
    }
}

struct Score: Codable {
    let tempo_bpm: Double
    let notes: [Note]
    var beats_per_measure: Int? = nil
    var beat_type: Int? = nil
    var endBeat: Double? = nil
    var meters: [Meter]? = nil
    var tempos: [Tempo]? = nil
    var measure_starts: [String]? = nil
}
