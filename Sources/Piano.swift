import SwiftUI
import AVFoundation

/// Klavierklang aus echten Aufnahmen: "Upright Piano KW" von FreePats (CC0).
/// Die Dateien lädt der GitHub-Build (siehe .github/workflows/build.yml).
final class Synth {
    static let shared = Synth()

    /// Datei, tiefste und höchste Taste, aufgenommene Taste, Schleifenanfang und -ende (0 = keine Schleife)
    private static let table: [(name: String, low: Int, high: Int, root: Int, loopStart: Int, loopEnd: Int)] = [
        ("A0vH", 21, 22, 21, 226952, 310216),
        ("B0vH", 23, 23, 23, 238766, 332736),
        ("C1vH", 24, 25, 24, 306378, 424657),
        ("D#1vH", 26, 28, 27, 345735, 461796),
        ("F#1vH", 29, 31, 30, 240705, 351556),
        ("A1vH", 32, 33, 33, 332232, 442432),
        ("B1vH", 34, 35, 35, 256475, 366932),
        ("C2vH", 36, 37, 36, 256636, 376577),
        ("D#2vH", 38, 40, 39, 288169, 398441),
        ("F#2vH", 41, 45, 42, 250236, 393511),
        ("B2vH", 46, 47, 47, 238940, 341297),
        ("C3vH", 48, 49, 48, 196763, 307070),
        ("D#3vH", 50, 52, 51, 162986, 240314),
        ("F#3vH", 53, 55, 54, 194343, 265634),
        ("A3vH", 56, 57, 57, 120679, 186801),
        ("B3vH", 58, 61, 59, 163021, 227577),
        ("D#4vH", 62, 64, 63, 151896, 217597),
        ("F#4vH", 65, 67, 66, 138527, 185330),
        ("A4vH", 68, 69, 69, 0, 0),
        ("B4vH", 70, 71, 71, 0, 0),
        ("C5vH", 72, 73, 72, 0, 0),
        ("D#5vH", 74, 76, 75, 0, 0),
        ("F#5vH", 77, 79, 78, 0, 0),
        ("A5vH", 80, 81, 81, 0, 0),
        ("B5vH", 82, 83, 83, 0, 0),
        ("C6vH", 84, 85, 84, 0, 0),
        ("D#6vH", 86, 88, 87, 0, 0),
        ("F#6vH", 89, 91, 90, 0, 0),
        ("A6vH", 92, 93, 93, 0, 0),
        ("B6vH", 94, 95, 95, 0, 0),
        ("C7vH", 96, 97, 96, 0, 0),
        ("D#7vH", 98, 100, 99, 0, 0),
        ("F#7vH", 101, 103, 102, 0, 0),
        ("A7vH", 104, 105, 105, 0, 0),
        ("B7vH", 106, 107, 107, 0, 0),
        ("C8vH", 108, 108, 108, 0, 0),
    ]

    private struct Sample {
        let low: Int, high: Int, root: Int, loopStart: Int, loopEnd: Int
        let rate: Double
        let left: [Float], right: [Float]
    }

    private struct Voice {
        let pitch: Int
        let sample: Int
        let step: Double
        var position: Double = 0
        var gain: Float = 1
        var held = true
    }

    private var samples: [Sample] = []
    private var voices: [Voice] = []
    private let lock = NSLock()
    private let engine = AVAudioEngine()
    private let rate: Double = 44100
    private var clickFrame = 1600
    func click() {
        if !engine.isRunning { try? engine.start() }
        lock.lock()
        clickFrame = 0
        lock.unlock()
    }
    private let maxVoices = 24

    private init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        voices.reserveCapacity(maxVoices + 1)
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        let node = AVAudioSourceNode(format: format) { [unowned self] _, _, frames, list in
            self.render(Int(frames), UnsafeMutableAudioBufferListPointer(list))
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let loaded = Synth.table.compactMap { Synth.load($0) }
            guard let self else { return }
            self.lock.lock(); self.samples = loaded; self.lock.unlock()
        }
    }

    private static func load(_ entry: (name: String, low: Int, high: Int, root: Int, loopStart: Int, loopEnd: Int)) -> Sample? {
        guard let url = Bundle.main.url(forResource: entry.name, withExtension: "flac"),
              let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil,
              let data = buffer.floatChannelData else { return nil }
        let count = Int(buffer.frameLength)
        let left = Array(UnsafeBufferPointer(start: data[0], count: count))
        let right = buffer.format.channelCount > 1 ? Array(UnsafeBufferPointer(start: data[1], count: count)) : left
        let loops = entry.loopEnd > entry.loopStart && entry.loopEnd < count
        return Sample(low: entry.low, high: entry.high, root: entry.root,
                      loopStart: loops ? entry.loopStart : 0, loopEnd: loops ? entry.loopEnd : 0,
                      rate: file.processingFormat.sampleRate, left: left, right: right)
    }

    private func render(_ frames: Int, _ buffers: UnsafeMutableAudioBufferListPointer) {
        guard buffers.count >= 2,
              let outLeft = buffers[0].mData?.assumingMemoryBound(to: Float.self),
              let outRight = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return }
        for i in 0..<frames { outLeft[i] = 0; outRight[i] = 0 }

        let release = Float(exp(-6.9 / (0.6 * rate)))   // Taste losgelassen: klingt in 0,6 s aus
        let sustain = Float(exp(-1.0 / (3.0 * rate)))   // gehaltener Ton wird in der Schleife leiser
        let volume: Float = 0.45

        lock.lock()
        defer { lock.unlock() }
        for frame in 0..<min(frames, 1600 - clickFrame) {
            let time = Double(clickFrame) / rate
            let tick = Float(0.18 * sin(2 * Double.pi * 1350 * time) * exp(-130 * time))
            outLeft[frame] = tick
            outRight[frame] = tick
            clickFrame += 1
        }
        var index = 0
        while index < voices.count {
            var voice = voices[index]
            let sample = samples[voice.sample]
            var finished = false
            for frame in 0..<frames {
                let i = Int(voice.position)
                if i + 1 >= sample.left.count || voice.gain < 0.001 { finished = true; break }
                let part = Float(voice.position - Double(i))
                let gain = voice.gain * volume
                outLeft[frame] += (sample.left[i] + (sample.left[i + 1] - sample.left[i]) * part) * gain
                outRight[frame] += (sample.right[i] + (sample.right[i + 1] - sample.right[i]) * part) * gain
                voice.position += voice.step
                if sample.loopEnd > 0 {
                    if voice.position >= Double(sample.loopStart) { voice.gain *= sustain }
                    if voice.position >= Double(sample.loopEnd) { voice.position -= Double(sample.loopEnd - sample.loopStart) }
                }
                if !voice.held { voice.gain *= release }
            }
            if finished {
                voices.remove(at: index)
            } else {
                voices[index] = voice
                index += 1
            }
        }
        // Viele Töne gleichzeitig sollen nicht kratzen
        for i in 0..<frames {
            outLeft[i] = Synth.soften(outLeft[i])
            outRight[i] = Synth.soften(outRight[i])
        }
    }

    private static func soften(_ x: Float) -> Float {
        let size = abs(x)
        if size <= 0.8 { return x }
        let limited = 0.8 + 0.2 * tanh((size - 0.8) / 0.2)
        return x < 0 ? -limited : limited
    }

    func on(_ pitch: Int) {
        if !engine.isRunning { try? engine.start() }
        lock.lock()
        defer { lock.unlock() }
        guard let found = samples.firstIndex(where: { pitch >= $0.low && pitch <= $0.high }) else { return }
        let sample = samples[found]
        for i in voices.indices where voices[i].pitch == pitch { voices[i].held = false }
        if voices.count >= maxVoices { voices.removeFirst() }
        let step = pow(2, Double(pitch - sample.root) / 12) * sample.rate / rate
        voices.append(Voice(pitch: pitch, sample: found, step: step))
    }

    func off(_ pitch: Int) {
        lock.lock()
        defer { lock.unlock() }
        for i in voices.indices where voices[i].pitch == pitch { voices[i].held = false }
    }
}

/// Klaviatur mit echtem Mehrfinger-Spiel.
final class KeysView: UIView {
    weak var midi: Midi?

    override func willMove(toWindow newWindow: UIWindow?) {
        if newWindow == nil {
            for pitch in Set(touched.values) { midi?.play(pitch, down: false, owner: .keyboard) }
            touched.removeAll()
        }
        super.willMove(toWindow: newWindow)
    }
    var onTouch: ((Int, Bool) -> Void)?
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
            let pressed: UIColor? = colors[key.pitch] ?? (touched.values.contains(key.pitch) ? .systemPurple : nil)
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
            touched[touch] = new
            if let o = old, !touched.values.contains(o) {
                midi?.play(o, down: false, owner: .keyboard)
                onTouch?(o, false)
            }
            if let n = new {
                midi?.play(n, down: true, owner: .keyboard)
                onTouch?(n, true)
            }
        }
        setNeedsDisplay()
    }

    override func touchesBegan(_ t: Set<UITouch>, with event: UIEvent?) { update(t, ended: false) }
    override func touchesMoved(_ t: Set<UITouch>, with event: UIEvent?) { update(t, ended: false) }
    override func touchesEnded(_ t: Set<UITouch>, with event: UIEvent?) { update(t, ended: true) }
    override func touchesCancelled(_ t: Set<UITouch>, with event: UIEvent?) { update(t, ended: true) }
}

struct PianoKeys: UIViewRepresentable {
    let midi: Midi
    var low: Int
    var high: Int
    var colors: [Int: UIColor] = [:]

    var onTouch: ((Int, Bool) -> Void)? = nil

    func makeUIView(context: Context) -> KeysView {
        _ = Synth.shared   // Aufnahmen schon vor dem ersten Anschlag laden
        let view = KeysView()
        view.isMultipleTouchEnabled = true
        view.backgroundColor = .black
        view.contentMode = .redraw
        return view
    }

    func updateUIView(_ view: KeysView, context: Context) {
        view.midi = midi
        view.onTouch = onTouch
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
        NavigationStack {
            VStack(spacing: 22) {
                HStack {
                    Label(midi.devices.first ?? "Bildschirmklavier", systemImage: midi.devices.isEmpty ? "pianokeys" : "cable.connector")
                        .font(.headline)
                    Spacer()
                    Stepper("Oktave \(octave)", value: $octave, in: 1...5).frame(maxWidth: 216)
                }
                .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                Spacer()
                VStack(spacing: 12) {
                    Text("MIDI-EINGANG").tracking(3).font(.caption.bold()).foregroundStyle(.secondary)
                    Text(midi.held.isEmpty ? "—" : midi.held.sorted().map(Midi.name).joined(separator: "  "))
                        .font(.system(size: 52, weight: .semibold, design: .rounded))
                        .foregroundStyle(.tint).lineLimit(1).minimumScaleFactor(0.35)
                }
                Spacer()
                PianoKeys(midi: midi, low: (octave + 1) * 12, high: (octave + 3) * 12 + 11, colors: colors)
                    .frame(minHeight: 125, maxHeight: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .shadow(color: .black.opacity(0.22), radius: 16, y: 8)
            }
            .padding(24)
            .background(LinearGradient(colors: [.accentColor.opacity(0.14), Color(uiColor: .systemGroupedBackground)], startPoint: .top, endPoint: .bottom))
            .navigationTitle("Freies Spiel")
        }
    }
}
