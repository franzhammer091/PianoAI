import Foundation

enum PracticeHand: String, CaseIterable, Codable {
    case both = "Beide", left = "Links", right = "Rechts"
    func includes(_ tone: Tone) -> Bool {
        self == .both || (self == .left) == tone.left
    }
}

struct PracticeOptions: Codable {
    var enabled = false
    var hand = PracticeHand.both
    var loop = false
    var click = false
    var first = 1
    var last = 1
}

struct PracticeRecord: Codable {
    var options = PracticeOptions()
    var beat = 0.0
    var correct = 0
    var errors = 0
    var rounds = 0
    var speed = 1.0
    var accuracy: String {
        guard correct + errors > 0 else { return "–" }
        return "\(Int((100.0 * Double(correct) / Double(correct + errors)).rounded())) %"
    }
}

struct Lesson {
    struct Chord {
        let start: Double
        var pitches: Set<Int>
    }
    let start, end: Double
    private(set) var chords = [Chord]()
    private var index = 0
    private(set) var accepted = Set<Int>()
    private(set) var waiting = false
    var target: Set<Int> { waiting ? chords[index].pitches : [] }

    init(_ music: Timeline, _ options: PracticeOptions, at position: Double) {
        start = music.bars[options.first - 1]
        end = options.last == music.bars.count ? music.length : music.bars[options.last]
        for tone in music.tones where tone.start >= start && tone.start < end && options.hand.includes(tone) {
            if let last = chords.last, tone.start - last.start < 0.055 {
                chords[chords.count - 1].pitches.insert(tone.pitch)
            } else {
                chords.append(Chord(start: tone.start, pitches: [tone.pitch]))
            }
        }
        seek(position)
    }

    mutating func seek(_ position: Double) {
        waiting = false
        accepted.removeAll()
        index = chords.firstIndex { $0.start >= position - 0.00001 } ?? chords.count
    }

    mutating func advance(to next: Double) -> Double {
        guard index < chords.count, chords[index].start <= next else { return min(next, end) }
        waiting = true
        return chords[index].start
    }

    // Only fresh attacks count. A held key cannot satisfy a repeated note.
    mutating func press(_ pitch: Int) -> Bool? {
        guard waiting else { return nil }
        guard target.contains(pitch) else { return false }
        guard accepted.insert(pitch).inserted else { return nil }
        if accepted == target {
            waiting = false
            accepted.removeAll()
            index += 1
        }
        return true
    }
}

struct RestMark {
    let time: Double
    let left: Bool
    let symbol: String
}

extension Timeline {
    func meter(at time: Double) -> Meter {
        meters.last { $0.beat <= time } ?? Meter(beat: 0, length: 4)
    }

    // Merge overlapping voices before quantizing silence, so releasing one
    // finger of a held chord never introduces a spurious rest.
    func rests(in index: Int) -> [RestMark] {
        let a = bars[index]
        let b = index + 1 < bars.count ? bars[index+1] : max(length, a + meter(at: a).length)
        var marks = [RestMark]()
        let symbols = ["\u{E4E3}", "\u{E4E4}", "\u{E4E5}", "\u{E4E6}", "\u{E4E7}", "\u{E4E8}"]
        for left in [true, false] {
            var cursor = a
            func gap(to stop: Double) {
                guard stop - cursor >= 0.12 else { return }
                if cursor == a && stop == b {
                    marks.append(RestMark(time: (a+b)/2, left: left, symbol: symbols[0]))
                    return
                }
                var ticks = Int(((stop - cursor) * 8).rounded())
                var offset = Int(((cursor - a) * 8).rounded())
                while ticks > 0 && marks.count < 128 {
                    let i = (0...5).first { (32 >> $0) <= ticks && offset % (32 >> $0) == 0 } ?? 5
                    let size = 32 >> i
                    marks.append(RestMark(time: a + Double(offset)/8, left: left, symbol: symbols[i]))
                    ticks -= size
                    offset += size
                }
            }
            for tone in tones {
                if tone.start >= b { break }
                guard tone.left == left && tone.end > cursor else { continue }
                gap(to: tone.start)
                cursor = tone.end
            }
            gap(to: b)
        }
        return marks
    }
}

struct WrittenTone {
    let tone: Tone
    let start, end: Double
    let continues, carried: Bool
    var beamNext: Double?
    var beamPrevious = false
}

extension Timeline {
    func barEnd(_ i: Int) -> Double {
        i + 1 < bars.count ? bars[i + 1] : max(length, bars[i] + meter(at: bars[i]).length)
    }

    func written(in index: Int) -> [WrittenTone] {
        let start = bars[index], end = barEnd(index)
        var notes = [WrittenTone]()
        var previous = [Bool: Int]()
        for tone in tones {
            if tone.start >= end { break }
            guard tone.end > start else { continue }
            var part = WrittenTone(tone: tone, start: max(start, tone.start), end: min(end, tone.end),
                                   continues: tone.end > end, carried: tone.start < start)
            if let i = previous[tone.left] {
                let prior = notes[i]
                if part.start > prior.start && abs(prior.end - part.start) < 0.06 &&
                    abs(prior.end - prior.start - 0.5) < 0.06 && abs(part.end - part.start - 0.5) < 0.06 &&
                    floor(prior.start - start) == floor(part.start - start) {
                    notes[i].beamNext = part.start
                    part.beamPrevious = true
                }
            }
            previous[tone.left] = notes.count
            notes.append(part)
        }
        return notes
    }
}
