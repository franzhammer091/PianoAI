import SwiftUI
import PDFKit
import Combine

struct PDFPages: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = PDFDocument(url: url)
        view.autoScales = true
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {}
}

struct PieceView: View {
    @ObservedObject var midi: Midi
    let piece: Piece
    @State private var score: Score?
    @State private var beat: Double = 0
    @State private var playing = false
    @State private var speed: Double = 1
    @State private var active: Set<Int> = []
    @State private var last = Date()
    private let clock = Timer.publish(every: 0.02, on: .main, in: .common).autoconnect()

    private var range: (low: Int, high: Int) {
        let pitches: [Int] = score?.notes.map { $0.pitch } ?? []
        let low: Int = (pitches.min() ?? 48) / 12 * 12
        let high: Int = (pitches.max() ?? 83) / 12 * 12 + 11
        return (low, high)
    }

    private var colors: [Int: UIColor] {
        var result: [Int: UIColor] = [:]
        for pitch in active { result[pitch] = .systemBlue }
        for pitch in midi.held { result[pitch] = active.contains(pitch) ? .systemGreen : .systemRed }
        return result
    }

    var body: some View {
        VStack(spacing: 10) {
            if let url = piece.pdf {
                PDFPages(url: url)
            } else {
                Spacer()
                Text("Für dieses Stück ist keine PDF gespeichert.").foregroundStyle(.secondary)
                Spacer()
            }
            if score != nil {
                HStack(spacing: 16) {
                    Button { toggle() } label: { Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 30) }
                        .buttonStyle(.borderedProminent)
                    Button { stop() } label: { Image(systemName: "stop.fill") }.buttonStyle(.bordered)
                    Slider(value: $speed, in: 0.3...1.5)
                    Text("\(Int(speed * 100)) %").monospacedDigit().frame(width: 60)
                }
                .padding(.horizontal)
            }
            PianoKeys(low: range.low, high: range.high, colors: colors).frame(height: 180)
        }
        .navigationTitle(piece.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .onAppear { score = piece.score() }
        .onDisappear { stop() }
        .onReceive(clock) { now in tick(now) }
    }

    private func toggle() {
        playing.toggle()
        last = Date()
        if !playing { silence() }
    }

    private func silence() {
        active.forEach { Synth.shared.off($0) }
        active = []
    }

    private func stop() {
        playing = false
        beat = 0
        silence()
    }

    private func tick(_ now: Date) {
        guard playing, let score = score else { return }
        beat += now.timeIntervalSince(last) * score.tempo_bpm * speed / 60
        last = now
        let sounding = Set(score.notes.filter { $0.begin <= beat && beat < $0.end - 0.05 }.map { $0.pitch })
        for pitch in active.subtracting(sounding) { Synth.shared.off(pitch) }
        for pitch in sounding.subtracting(active) { Synth.shared.on(pitch) }
        active = sounding
        if beat > (score.notes.map { $0.end }.max() ?? 0) { stop() }
    }
}
