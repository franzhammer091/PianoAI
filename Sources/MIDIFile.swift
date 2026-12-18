import Foundation

struct Meter: Codable {
    let beat: Double
    let length: Double
    var denominator: Int? = nil
}

struct Tempo: Codable {
    let beat: Double
    let bpm: Double
}

/// Standard MIDI files with a shared tick clock (format 0 or 1).
struct MIDIFile {
    enum Failure: LocalizedError {
        case invalid, unsupported, empty
        var errorDescription: String? {
            switch self {
            case .invalid: return "Die MIDI-Datei ist beschädigt."
            case .unsupported: return "Bitte MIDI-Format 0 oder 1 mit musikalischer Zeitbasis verwenden."
            case .empty: return "Keine spielbaren Noten gefunden."
            }
        }
    }

    private let bytes: [UInt8]
    private var cursor = 0
    private var limit: Int
    init(_ data: Data) {
        bytes = Array(data)
        limit = data.count
    }

    private mutating func read(_ count: Int = 1) throws -> Int {
        guard cursor + count <= limit else { throw Failure.invalid }
        var result = 0
        for _ in 0..<count {
            result = result << 8 | Int(bytes[cursor])
            cursor += 1
        }
        return result
    }

    private mutating func variable() throws -> Int {
        var value = 0
        for _ in 0..<4 {
            let b = try read()
            value = (value << 7) | (b & 127)
            if b < 128 { return value }
        }
        throw Failure.invalid
    }

    mutating func decode() throws -> Score {
        guard try read(4) == 0x4d546864, try read(4) == 6 else { throw Failure.invalid }
        let format = try read(2), tracks = try read(2), division = try read(2)
        guard format <= 1, (1...32767).contains(division) else { throw Failure.unsupported }
        var endTick = 0
        var notes = [Note]()
        var meters = [Meter(beat: 0, length: 4)]
        var tempos = [Tempo(beat: 0, bpm: 120)]
        for _ in 0..<tracks {
            limit = bytes.count
            guard try read(4) == 0x4d54726b else { throw Failure.invalid }
            let length = try read(4)
            limit = cursor + length
            guard limit <= bytes.count else { throw Failure.invalid }
            var tick = 0, status = 0
            var held = [Int: Int]()
            func close(_ key: Int) {
                guard let start = held.removeValue(forKey: key), tick > start else { return }
                notes.append(Note(pitch: key % 128, start: "\(start)/\(division)",
                                  duration: "\(tick - start)/\(division)"))
            }
            while cursor < limit {
                tick += try variable()
                guard cursor < limit else { throw Failure.invalid }
                if bytes[cursor] >= 128 { status = try read() }
                if status == 255 || status == 240 || status == 247 {
                    let type = status == 255 ? try read() : -1
                    let size = try variable()
                    guard cursor + size <= limit else { throw Failure.invalid }
                    if type == 88 && size == 4 {
                        let numerator = try read(), power = try read()
                        _ = try read(2)
                        guard numerator > 0, power <= 7 else { throw Failure.invalid }
                        meters.append(Meter(beat: Double(tick) / Double(division),
                                            length: Double(numerator * 4) / Double(1 << power), denominator: 1 << power))
                    } else if type == 81 && size == 3 {
                        let micros = try read(3)
                        guard micros > 0 else { throw Failure.invalid }
                        tempos.append(Tempo(beat: Double(tick) / Double(division), bpm: 60_000_000 / Double(micros)))
                    } else { cursor += size }
                    status = 0
                    continue
                }
                guard (128..<240).contains(status) else { throw Failure.invalid }
                let kind = status >> 4
                let pitch = try read()
                let velocity = (kind == 12 || kind == 13) ? 0 : try read()
                guard pitch < 128, velocity < 128 else { throw Failure.invalid }
                let channel = status & 15
                if (kind == 8 || kind == 9) && channel != 9 {
                    let key = channel * 128 + pitch
                    close(key)
                    if kind == 9 && velocity > 0 { held[key] = tick }
                }
            }
            endTick = max(endTick, tick)
            for key in Array(held.keys) { close(key) }
        }
        guard !notes.isEmpty else { throw Failure.empty }
        tempos.sort { $0.beat < $1.beat }
        return Score(tempo_bpm: tempos.last(where: { $0.beat == 0 })?.bpm ?? 120,
                     notes: notes, endBeat: Double(endTick) / Double(division), meters: meters, tempos: tempos)
    }
}

struct Tone {
    let pitch: Int
    let start, end: Double
    let left: Bool
}

struct Timeline {
    let tones: [Tone]
    let length: Double
    let low, high: Int
    let tempos: [Tempo]
    let meters: [Meter]
    let bars: [Double]
    let pageStarts: [Int: Int]

    init(_ score: Score) {
        let events: [Tone] = score.notes.compactMap { note in
            let a = note.begin, b = note.end
            guard (0...127).contains(note.pitch), a >= 0, b > a, b < 1_000_000 else { return nil }
            return Tone(pitch: note.pitch, start: a, end: b,
                        left: note.hand.map { $0 == "left" } ?? (note.pitch < 60))
        }.sorted { $0.start < $1.start }
        tones = events
        let last = events.map(\.end).max() ?? 0
        let trailing = score.endBeat ?? last
        length = last > 0 && trailing < 1_000_000 ? max(last, trailing) : last
        low = min(48, (events.map(\.pitch).min() ?? 48) / 12 * 12)
        high = max(83, (events.map(\.pitch).max() ?? 83) / 12 * 12 + 11)
        tempos = [Tempo(beat: 0, bpm: score.tempo_bpm)] + (score.tempos ?? [])
        let denominator = max(1, score.beat_type ?? 4)
        let base = Double(score.beats_per_measure ?? 4) * 4 / Double(denominator)
        meters = (score.meters ?? [Meter(beat: 0, length: base, denominator: denominator)])
            .filter { $0.length >= 0.125 && $0.length <= 256 }.sorted { $0.beat < $1.beat }
        let end = length
        var starts = (score.measure_starts ?? []).map(Note.value).filter { $0 >= 0 && $0 < end }
        if starts.isEmpty {
            var beat = 0.0, size = 4.0, i = 0
            while beat < end {
                while i < meters.count && meters[i].beat <= beat {
                    size = max(0.125, meters[i].length)
                    i += 1
                }
                starts.append(beat)
                beat = min(beat + size, i < meters.count ? meters[i].beat : end)
            }
        }
        bars = Array(Set(starts + [0])).sorted()
        var pages = [Int: Int]()
        for note in score.notes {
            guard let id = note.id, id.first == "s", let number = note.measure,
                  let page = Int(id.dropFirst().prefix(while: { $0.isNumber })) else { continue }
            pages[page] = min(pages[page] ?? Int.max, number - 1)
        }
        pageStarts = pages
    }

    func advance(_ beat: Double, seconds: Double) -> Double {
        var position = beat, remaining = seconds
        var rate = 2.0
        for t in tempos where t.bpm > 0 {
            if t.beat > position {
                let interval = (t.beat - position) / rate
                if remaining < interval { break }
                remaining -= interval
                position = t.beat
            }
            rate = t.bpm / 60
        }
        return min(length, position + remaining * rate)
    }
}
