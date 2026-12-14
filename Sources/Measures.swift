import Foundation

struct MeasureWindow {
    let boundaries: [Double]
    let index: Int
    let count: Int

    init(_ music: Timeline, _ beat: Double, _ count: Int) {
        self.count = count
        boundaries = music.bars + [music.length]
        let current = music.bars.lastIndex { $0 <= beat } ?? 0
        index = current / count * count
    }

    var start: Double { boundaries[index] }
    var end: Double { boundaries[min(index + count, boundaries.count - 1)] }
    func adjacent(_ forward: Bool) -> Double {
        boundaries[min(max(0, index + (forward ? count : -count)), boundaries.count - 2)]
    }
}

struct PrintedBar {
    let page, left, right, top, bottom, gap: Int
    let first: Bool
    var crop: CGRect {
        CGRect(x: left, y: top - 4 * gap, width: right - left, height: bottom - top + 8 * gap)
    }
}

/// Pixel coordinates in the upright page raster, origin at the top left.
struct SheetPixels {
    let bytes: [UInt8]
    let width: Int
    var height: Int { bytes.count / width }

    func measures(page: Int) -> [PrintedBar] {
        let darkness = (0..<height).map { y in
            bytes[(y * width)..<((y + 1) * width)].reduce(0) { $0 + 255 - Int($1) } / width
        }
        var candidates = [(Int, Int, Int)]()
        var y = 2
        while y < height - 23 {
            defer { y += 1 }
            guard darkness[y] > 44, darkness[y] >= darkness[y-1], darkness[y] >= darkness[y+1] else { continue }
            var best = 0, separation = 0
            for gap in 5...26 where y + gap * 4 + 2 < height {
                var score = 0
                for n in 1...4 {
                    let center = y + gap * n
                    let strength = darkness[(center-2)...(center+2)].max() ?? 0
                    if strength < 40 { score = 0; break }
                    score += strength * 2 + darkness[center]
                }
                if score > best { best = score; separation = gap }
            }
            if separation > 0 {
                candidates.append((y, separation, best + darkness[y] * 3))
            }
        }
        var groups = [(Int, Int)]()
        for (start, gap, strength) in candidates.sorted(by: { $0.2 > $1.2 }) where strength > 955 {
            if !groups.contains(where: { start < $0.0 + 5 * $0.1 && start + 5 * gap > $0.0 }) {
                groups.append((start, gap))
            }
        }
        groups.sort { $0.0 < $1.0 }
        var output = [PrintedBar]()
        for i in stride(from: 0, to: groups.count - 1, by: 2) {
            let (top, gap) = groups[i]
            let bottom = groups[i+1].0 + 4 * groups[i+1].1
            guard bottom - top < gap * 25 else { continue }
            var lines = [Int]()
            for x in 1..<(width - 1) {
                var hits = 0
                var miss = 0
                for row in top...bottom {
                    let p = row * width + x
                    if min(bytes[p-1], bytes[p], bytes[p+1]) < 196 { hits += 1; miss = 0 } else { miss += 1 }
                    if miss > 4 { break }
                }
                if hits * 10 > (bottom - top) * 8 && x - (lines.last ?? -100) > gap {
                    lines.append(x + 1)
                }
            }
            // Some editions omit the outer barlines.
            func staff(_ x: Int) -> Bool {
                var hits = 0
                for n in 0...4 {
                    let p = (top + n * gap) * width + x
                    if min(bytes[p-width], bytes[p], bytes[p+width]) < 213 { hits += 1 }
                }
                return hits >= 3
            }
            guard let l = (0..<width).first(where: staff), let r = (0..<width).last(where: staff) else { continue }
            lines = lines.filter { $0 > l + gap * 3 && $0 < r - gap * 2 }
            lines.insert(max(0,l-gap), at: 0)
            lines.append(min(width, r+2))
            for j in 1..<lines.count {
                output.append(PrintedBar(page: page, left: lines[j-1], right: lines[j],
                                         top: top, bottom: bottom, gap: gap, first: j == 1))
            }
        }
        return output
    }
}

struct PrintedNote {
    let x, y: Double
    let tone: Tone
}

extension SheetPixels {
    // Match simultaneous notes together. A gap-sized patch scores noteheads
    // above thin staff lines; the beat position acts as a spacing prior.
    func locate(_ bar: PrintedBar, tones: [Tone], start: Double, end: Double) -> [PrintedNote] {
        let chords = Dictionary(grouping: tones, by: \.start)
        let g = bar.gap
        let first = min(bar.left + (bar.first ? 9 : 2) * g, bar.right - g)
        var previous = first - 2 * g
        var result = [PrintedNote]()
        let spacing = max(1, min(g, (bar.right - first) / max(1, chords.count)))
        for (i, time) in chords.keys.sorted().enumerated() {
            guard let chord = chords[time] else { continue }
            let estimate = first + Int(Double(bar.right - first) * (time - start) / (end - start))
            let radius = max(3 * g, (bar.right - bar.left) / 5)
            let hi = min(bar.right - g - (chords.count - i - 1) * spacing, estimate + radius)
            let lo = max(previous + spacing, first - g, min(hi, estimate - radius), g)
            guard lo <= hi else { continue }
            let rows = chord.map { tone -> Int in
                let p = tone.pitch
                let step = (p / 12) * 7 + [0,0,1,1,2,3,3,4,4,5,5,6][p % 12]
                let bass = tone.left
                return (bass ? bar.bottom : bar.top + 4*g) - (step - (bass ? 25 : 37)) * g / 2
            }
            var best = -Double.infinity, bestX = lo
            var bestRows = rows
            for x in lo...hi {
                var score = 0.0, ys = [Int]()
                for row in rows {
                    var peak = -1, bestY = row
                    for y in [row, row - g/2, row + g/2] where y >= g && y < height - g {
                        var ink = 0
                        for dy in stride(from: -g/3, through: g/3, by: 2) {
                            for dx in stride(from: -g/2, through: g/2, by: 2) {
                                ink += 255 - Int(bytes[(y + dy) * width + x + dx])
                            }
                        }
                        if ink > peak { peak = ink; bestY = y }
                    }
                    score += Double(peak)
                    ys.append(bestY)
                }
                score /= Double(chord.count * g * g)
                score -= 15 * Double(abs(x - estimate)) / Double(radius)
                if score > best { best = score; bestX = x; bestRows = ys }
            }
            previous = bestX
            for (note, y) in zip(chord, bestRows) {
                result.append(PrintedNote(x: Double(bestX), y: Double(y), tone: note))
            }
        }
        return result
    }
}
