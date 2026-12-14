import SwiftUI
import CoreText

struct FallingNotes: View {
    let music: Timeline
    let beat: Double
    @AppStorage("labels") private var labels = false

    var body: some View {
        Canvas { context, size in
            let w = size.width / CGFloat((music.high - music.low + 1) / 12 * 7)
            let unit = size.height / 8
            for i in 0...8 {
                let y = size.height - (CGFloat(i) - CGFloat(beat.truncatingRemainder(dividingBy: 1))) * unit
                context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(.white.opacity(0.1)))
            }
            for octave in 0...((music.high - music.low + 1) / 12) {
                let i = CGFloat(octave * 7) * w
                context.fill(Path(CGRect(x: i, y: 0, width: 1, height: size.height)), with: .color(.white.opacity(0.12)))
            }
            let offsets: [CGFloat] = [0.5, 1, 1.5, 2, 2.5, 3.5, 4, 4.5, 5, 5.5, 6, 6.5]
            for tone in music.tones {
                if tone.start > beat + 8 { break }
                if tone.end <= beat { continue }
                let index = tone.pitch - music.low
                let offset = offsets[index % 12]
                let x = (CGFloat(index / 12 * 7) + offset) * w
                let width = w * (offset.rounded() == offset ? 0.57 : 0.9)
                let bottom = size.height - CGFloat(tone.start - beat) * unit
                let h = max(6, CGFloat(tone.end - tone.start) * unit - 2)
                let rect = CGRect(x: x - width / 2, y: bottom - h, width: width, height: h)
                let color = tone.left ? Color.cyan : Color(red: 0.72, green: 0.54, blue: 1)
                let shape = Path(roundedRect: rect, cornerRadius: min(6, width / 3))
                context.fill(shape, with: .color(color.opacity(tone.start <= beat ? 1 : 0.8)))
                if labels && h > 18 && width > 23 {
                    context.draw(Text(Midi.name(tone.pitch)).font(.caption2.bold()).foregroundColor(.black),
                                 at: CGPoint(x: x, y: bottom - 10))
                }
            }
        }
        .background(Color(red: 0.06, green: 0.07, blue: 0.13))
        .clipped()
    }
}

struct Staves: UIViewRepresentable {
    let music: Timeline
    let beat: Double
    let mode: DisplayMode

    func makeUIView(context: Context) -> MusicPaper { MusicPaper() }
    func updateUIView(_ view: MusicPaper, context: Context) {
        view.music = music
        view.beat = beat
        view.mode = mode
        view.setNeedsDisplay()
    }
}

struct PaperLayout {
    let rows, span: Int
    let height, gap: CGFloat
    var duration: Double { Double(rows * span) }

    init(_ size: CGSize, _ mode: DisplayMode) {
        rows = mode == .two ? 2 : mode == .five ? 5 : max(6, Int(size.height / 134))
        height = size.height / CGFloat(rows)
        gap = min(height / 21, size.width / 60, 17)
        span = min(16, max(4, Int(size.width / max(1, gap * 28)) * 4))
    }
}

final class MusicPaper: UIView {
    var music: Timeline?
    var beat = 0.0
    var mode = DisplayMode.page
    private static let register: Void = {
        if let url = Bundle.main.url(forResource: "Bravura", withExtension: "otf") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }()

    override func draw(_ rect: CGRect) {
        guard let music, let c = UIGraphicsGetCurrentContext(), bounds.width > 0 else { return }
        _ = Self.register
        UIColor(red: 0.99, green: 0.985, blue: 0.96, alpha: 1).setFill()
        c.fill(bounds)
        let layout = PaperLayout(bounds.size, mode)
        let rows = layout.rows, span = layout.span
        let height = layout.height, gap = layout.gap
        let first = Int(beat) / (rows * span) * rows * span
        let left = gap * 6
        let scale = (bounds.width - left - 18) / CGFloat(span)
        let ink = UIColor(white: 0.13, alpha: 1)
        let font = UIFont(name: "Bravura", size: gap * 4) ?? .systemFont(ofSize: gap * 4)
        func glyph(_ text: String, _ x: CGFloat, _ y: CGFloat, _ color: UIColor) {
            (text as NSString).draw(at: CGPoint(x: x, y: y - font.ascender),
                                    withAttributes: [.font: font, .foregroundColor: color])
        }
        func line(_ x: CGFloat, _ y: CGFloat, _ u: CGFloat, _ v: CGFloat, _ color: UIColor, _ width: CGFloat = 0.8) {
            c.setStrokeColor(color.cgColor)
            c.setLineWidth(width)
            c.move(to: CGPoint(x: x, y: y))
            c.addLine(to: CGPoint(x: u, y: v))
            c.strokePath()
        }
        for row in 0..<rows {
            let from = Double(first + row * span)
            if from >= music.length { break }
            let until = from + Double(span)
            let top = height * (CGFloat(row) + 0.5) - 6.5 * gap
            let bottom = top + 13 * gap
            func xpos(_ time: Double) -> CGFloat { left + CGFloat(time - from) * scale }
            if beat >= from && beat < until {
                c.setFillColor(UIColor.systemIndigo.withAlphaComponent(0.055).cgColor)
                c.fill(CGRect(x: 0, y: height * CGFloat(row), width: bounds.width, height: height))
                line(xpos(beat), top - gap, xpos(beat), bottom + gap, .systemIndigo, 2)
            }
            for i in [0,1,2,3,4,9,10,11,12,13] {
                let y = top + CGFloat(i) * gap
                line(10, y, bounds.width - 10, y, ink.withAlphaComponent(0.6))
            }
            line(10, top, 10, bottom, ink)
            glyph("\u{E050}", 13, top + 3 * gap, ink)
            glyph("\u{E062}", 13, bottom - 3 * gap, ink)
            let bars = music.bars.isEmpty ? Array(stride(from: from, to: until, by: 4.0)) : music.bars
            for t in bars where t >= from && t < until {
                let x = xpos(t) - gap
                line(x, top, x, bottom, ink.withAlphaComponent(0.5))
            }
            for tone in music.tones {
                if tone.start >= until { break }
                if tone.start < from { continue }
                let p = tone.pitch
                let step = (p / 12) * 7 + [0,0,1,1,2,3,3,4,4,5,5,6][p % 12]
                let bass = step < 35
                let base = bass ? bottom : top + gap * 4
                let delta = step - (bass ? 25 : 37)
                let y = base - CGFloat(delta) * gap / 2
                let x = xpos(tone.start)
                let active = tone.start <= beat && beat < tone.end
                let color: UIColor = active ? (tone.left ? .systemBlue : .systemPurple) : ink
                if active {
                    c.setFillColor(color.withAlphaComponent(0.25).cgColor)
                    c.fillEllipse(in: CGRect(x: x - gap, y: y - gap * 1.5, width: gap * 3, height: gap * 3))
                }
                for n in stride(from: 10, through: max(8, delta), by: 2) {
                    let ly = base - CGFloat(n) * gap / 2
                    line(x - gap / 3, ly, x + gap * 1.6, ly, ink)
                }
                for n in stride(from: -2, through: min(0, delta), by: -2) {
                    let ly = base - CGFloat(n) * gap / 2
                    line(x - gap / 3, ly, x + gap * 1.6, ly, ink)
                }
                if [1,3,6,8,10].contains(p % 12) { glyph("\u{E262}", x - gap * 1.2, y, color) }
                let duration = tone.end - tone.start
                glyph(duration >= 3.95 ? "\u{E0A2}" : duration >= 1.95 ? "\u{E0A3}" : "\u{E0A4}", x, y, color)
                if duration < 3.95 {
                    let up = delta < 4
                    let sx = up ? x + gap * 1.15 : x
                    let sy = y + (up ? -3.2 : 3.2) * gap
                    line(sx, y, sx, sy, color, max(0.8, gap * 0.12))
                    if duration < 0.95 {
                        let flag = duration < 0.47 ? (up ? "\u{E242}" : "\u{E243}") : (up ? "\u{E240}" : "\u{E241}")
                        glyph(flag, sx, sy, color)
                    }
                }
            }
        }
    }
}
