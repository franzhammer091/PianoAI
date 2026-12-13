import SwiftUI
import AVFoundation

/// Kleiner Klavierklang aus drei Obertönen, ganz ohne Sounddateien.
final class Synth {
    static let shared = Synth()
    private struct Voice { var phase: Double = 0; var age: Double = 0; var release: Double = 1; var held = true }
    private var voices: [Int: Voice] = [:]
    private let lock = NSLock()
    private let engine = AVAudioEngine()

    private init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        let rate: Double = 44100
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
        let node = AVAudioSourceNode(format: format) { [unowned self] _, _, frames, list in
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            self.lock.lock()
            for frame in 0..<Int(frames) {
                var mix: Double = 0
                for (pitch, var v) in self.voices {
                    let hz: Double = 440 * pow(2, Double(pitch - 69) / 12)
                    v.phase += 2 * Double.pi * hz / rate
                    v.age += 1 / rate
                    if !v.held { v.release *= 0.9995 }
                    let tone: Double = sin(v.phase) + 0.4 * sin(2 * v.phase) + 0.15 * sin(3 * v.phase)
                    let attack: Double = min(1, v.age * 200)
                    mix += tone * attack * exp(-v.age * 1.6) * v.release * 0.16
                    self.voices[pitch] = (v.release < 0.001 || v.age > 6) ? nil : v
                }
                let sample = Float(max(-1, min(1, mix)))
                for buffer in buffers { buffer.mData?.assumingMemoryBound(to: Float.self)[frame] = sample }
            }
            self.lock.unlock()
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }

    func on(_ pitch: Int) {
        if !engine.isRunning { try? engine.start() }
        lock.lock(); voices[pitch] = Voice(); lock.unlock()
    }

    func off(_ pitch: Int) {
        lock.lock(); voices[pitch]?.held = false; lock.unlock()
    }
}

/// Klaviatur mit echtem Mehrfinger-Spiel.
final class KeysView: UIView {
    var low = 48, high = 83
    var colors: [Int: UIColor] = [:]
    private var touched: [UITouch: Int] = [:]
    private let black: Set<Int> = [1, 3, 6, 8, 10]

    private func keys() -> [(pitch: Int, rect: CGRect, dark: Bool)] {
        let whites: [Int] = (low...high).filter { !black.contains($0 % 12) }
        let w: CGFloat = bounds.width / CGFloat(max(1, whites.count))
        var result: [(pitch: Int, rect: CGRect, dark: Bool)] = []
        for (i, pitch) in whites.enumerated() {
            result.append((pitch, CGRect(x: CGFloat(i) * w, y: 0, width: w, height: bounds.height), false))
        }
        for (i, pitch) in whites.enumerated() where pitch < high && black.contains((pitch + 1) % 12) {
            let x: CGFloat = CGFloat(i + 1) * w - w * 0.31
            result.append((pitch + 1, CGRect(x: x, y: 0, width: w * 0.62, height: bounds.height * 0.62), true))
        }
        return result
    }

    override func draw(_ area: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        for key in keys() {
            let pressed: UIColor? = touched.values.contains(key.pitch) ? .systemPurple : colors[key.pitch]
            let top: UIColor = pressed ?? (key.dark ? UIColor(white: 0.22, alpha: 1) : UIColor(white: 0.90, alpha: 1))
            let bottom: UIColor = pressed ?? (key.dark ? UIColor(white: 0.04, alpha: 1) : .white)
            let shape = UIBezierPath(roundedRect: key.rect.insetBy(dx: 1, dy: 0),
                                     byRoundingCorners: [.bottomLeft, .bottomRight], cornerRadii: CGSize(width: 7, height: 7))
            context.saveGState()
            shape.addClip()
            let list = [top.cgColor, bottom.cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: nil, colors: list, locations: nil) {
                context.drawLinearGradient(gradient, start: key.rect.origin,
                                           end: CGPoint(x: key.rect.minX, y: key.rect.maxY), options: [])
            }
            context.restoreGState()
        }
        UIColor.systemRed.withAlphaComponent(0.7).setFill()
        context.fill(CGRect(x: 0, y: 0, width: bounds.width, height: 4))
    }

    private func pitch(at point: CGPoint) -> Int? {
        keys().reversed().first { $0.rect.contains(point) }?.pitch
    }

    private func update(_ touches: Set<UITouch>, ended: Bool) {
        for touch in touches {
            let old: Int? = touched[touch]
            let new: Int? = ended ? nil : pitch(at: touch.location(in: self))
            if old == new { continue }
            if let o = old { Synth.shared.off(o) }
            if let n = new { Synth.shared.on(n) }
            touched[touch] = new
        }
        setNeedsDisplay()
    }

    override func touchesBegan(_ t: Set<UITouch>, with event: UIEvent?) { update(t, ended: false) }
    override func touchesMoved(_ t: Set<UITouch>, with event: UIEvent?) { update(t, ended: false) }
    override func touchesEnded(_ t: Set<UITouch>, with event: UIEvent?) { update(t, ended: true) }
    override func touchesCancelled(_ t: Set<UITouch>, with event: UIEvent?) { update(t, ended: true) }
}

struct PianoKeys: UIViewRepresentable {
    var low: Int
    var high: Int
    var colors: [Int: UIColor] = [:]

    func makeUIView(context: Context) -> KeysView {
        let view = KeysView()
        view.isMultipleTouchEnabled = true
        view.backgroundColor = .black
        view.contentMode = .redraw
        return view
    }

    func updateUIView(_ view: KeysView, context: Context) {
        view.low = low
        view.high = high
        view.colors = colors
        view.setNeedsDisplay()
    }
}

struct FreePlayView: View {
    @ObservedObject var midi: Midi
    @State private var octave: Int = 3

    private var colors: [Int: UIColor] {
        var result: [Int: UIColor] = [:]
        for pitch in midi.held { result[pitch] = .systemPurple }
        return result
    }

    var body: some View {
        VStack(spacing: 20) {
            Text("Klavier").font(.largeTitle.bold())
            Label(midi.devices.first ?? "Kein MIDI-Klavier", systemImage: "cable.connector")
                .foregroundStyle(midi.devices.isEmpty ? Color.secondary : Color.green)
            Stepper("Oktave \(octave)", value: $octave, in: 1...5).frame(width: 240)
            Spacer()
            PianoKeys(low: (octave + 1) * 12, high: (octave + 3) * 12 + 11, colors: colors).frame(height: 300)
        }
        .padding()
    }
}
