import SwiftUI
import PDFKit

struct PrintedMeasure {
    let bar: PrintedBar
    let image: CGImage
    let notes: [PrintedNote]
    let start, end: Double

    func cursor(_ beat: Double) -> Double {
        let before = notes.last { $0.tone.start <= beat }
        let after = notes.first { $0.tone.start > beat }
        let x = before?.x ?? Double(bar.left)
        let next = after?.x ?? Double(bar.right)
        let a = before?.tone.start ?? start, b = after?.tone.start ?? end
        return x + (next - x) * (beat - a) / max(0.001, b - a)
    }
}

enum PrintedScore {
    static func load(_ url: URL, _ music: Timeline) -> [Int: PrintedMeasure] {
        guard let doc = PDFDocument(url: url) else { return [:] }
        var result = [Int: PrintedMeasure]()
        var index = 0
        for pageIndex in 0..<doc.pageCount {
            if Task.isCancelled { break }
            autoreleasepool {
                guard let page = doc.page(at: pageIndex) else { return }
                let rect = page.bounds(for: .cropBox)
                guard rect.width > 0, rect.height > 0, rect.height / rect.width < 5 else { return }
                let width = 1400, height = Int(1400 * rect.height / rect.width)
                guard height > 40,
                      let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
                context.setFillColor(gray: 1, alpha: 1)
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                let scale = CGFloat(width) / rect.width
                context.scaleBy(x: scale, y: scale)
                page.draw(with: .cropBox, to: context)
                guard let data = context.data, let image = context.makeImage() else { return }
                let pixels = SheetPixels(bytes: Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self),
                                                                          count: width * height)), width: width)
                let bars = pixels.measures(page: pageIndex)
                index = music.pageStarts[pageIndex] ?? index
                let limit = music.pageStarts[pageIndex + 1] ?? music.bars.count
                guard index >= 0, limit <= music.bars.count else { return }
                if music.pageStarts[pageIndex + 1] != nil || pageIndex == doc.pageCount - 1 {
                    guard bars.count == limit - index else { return }
                }
                for bar in bars where index < limit {
                    let start = music.bars[index]
                    let end = index + 1 < music.bars.count ? music.bars[index + 1] : music.length
                    let tones = music.tones.filter { $0.start >= start && $0.start < end }
                    let notes = pixels.locate(bar, tones: tones, start: start, end: end)
                    result[index] = PrintedMeasure(bar: bar, image: image, notes: notes, start: start, end: end)
                    index += 1
                }
            }
        }
        return result
    }
}

struct OriginalStrip: View {
    let measures: [PrintedMeasure]
    let beat: Double

    var body: some View {
        Canvas { context, size in
            var lines = [[PrintedMeasure]]()
            for item in measures {
                if lines.isEmpty || item.bar.first { lines.append([]) }
                lines[lines.count - 1].append(item)
            }
            let widths = lines.map { line in line.reduce(CGFloat.zero) { $0 + $1.bar.crop.width } }
            let heights = lines.map { $0[0].bar.crop.height }
            let scale = min(size.width / (widths.max() ?? 1), size.height / heights.reduce(0, +))
            var y = (size.height - heights.reduce(0, +) * scale) / 2
            for (i, line) in lines.enumerated() {
                var x = (size.width - widths[i] * scale) / 2
                for item in line {
                    let crop = item.bar.crop
                    let dest = CGRect(x: x, y: y, width: crop.width * scale, height: crop.height * scale)
                    var layer = context
                    layer.clip(to: Path(dest))
                    let origin = CGPoint(x: x - crop.minX * scale, y: y - crop.minY * scale)
                    let frame = CGRect(origin: origin, size: CGSize(width: CGFloat(item.image.width) * scale,
                                                                    height: CGFloat(item.image.height) * scale))
                    layer.draw(Image(decorative: item.image, scale: 1), in: frame)
                    if beat >= item.start && beat < item.end {
                        let cursor = origin.x + CGFloat(item.cursor(beat)) * scale
                        layer.fill(Path(CGRect(x: cursor - 1.5, y: y, width: 3, height: dest.height)), with: .color(.indigo.opacity(0.8)))
                    }
                    for note in item.notes where note.tone.start <= beat && beat < note.tone.end {
                        let r = CGFloat(item.bar.gap) * scale
                        let mark = CGRect(x: origin.x + CGFloat(note.x) * scale - r,
                                          y: origin.y + CGFloat(note.y) * scale - r,
                                          width: 2 * r, height: 2 * r)
                        layer.fill(Path(ellipseIn: mark), with: .color((note.tone.left ? Color.cyan : .purple).opacity(0.55)))
                    }
                    x += dest.width
                }
                y += heights[i] * scale
            }
        }.background(.white)
    }
}
