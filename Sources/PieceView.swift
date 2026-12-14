import SwiftUI
import PDFKit
import Combine

struct PDFPages: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = PDFDocument(url: url)
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.autoScales = true
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {}
}

struct PieceView: View {
    @ObservedObject var midi: Midi
    let piece: Piece
    @Environment(\.scenePhase) private var phase
    @AppStorage("mode") private var initial = DisplayMode.page
    @AppStorage("speed") private var initialSpeed = 1.0
    @AppStorage("keys") private var showKeys = true
    @AppStorage("sound") private var sound = true
    @State private var mode = DisplayMode.page
    @State private var printBars = [Int: PrintedMeasure]()
    @State private var preparing = false
    @State private var music: Timeline?
    @State private var beat = 0.0
    @State private var speed = 1.0
    @State private var playing = false
    @State private var controls = true
    @State private var full = false
    @State private var active = [Int: Double]()
    @State private var last = Date()
    private let clock = Timer.publish(every: 1.0 / 40, on: .main, in: .common).autoconnect()

    private var colors: [Int: UIColor] {
        var result = [Int: UIColor]()
        for pitch in active.keys { result[pitch] = .systemBlue }
        for pitch in midi.held { result[pitch] = active[pitch] != nil ? .systemGreen : .systemRed }
        return result
    }

    var body: some View {
        VStack(spacing: 0) {
            if let music {
                if !full {
                    Picker("Ansicht", selection: $mode) {
                        ForEach(DisplayMode.allCases) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }.pickerStyle(.segmented).padding(10)
                }
                if mode == .roll {
                    FallingNotes(music: music, beat: beat)
                } else if mode == .page, let url = piece.pdf {
                    PDFPages(url: url).simultaneousGesture(TapGesture().onEnded { if full { controls.toggle() } })
                } else {
                    let window = MeasureWindow(music, beat, mode.count)
                    let indices = window.index..<min(window.index + mode.count, music.bars.count)
                    let originals = indices.compactMap { printBars[$0] }
                    Group {
                        if originals.count == indices.count {
                            OriginalStrip(measures: originals, beat: beat)
                        } else {
                            Staves(music: music, beat: beat, mode: mode)
                                .overlay(alignment: .bottomLeading) {
                                    if piece.pdf != nil {
                                        Text(preparing ? "Original wird vorbereitet …" : "Digitale Ansicht · Taktpositionen unsicher")
                                            .font(.caption).padding(5).background(.regularMaterial)
                                    }
                                }
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { if full { controls.toggle() } }
                    .gesture(DragGesture(minimumDistance: 45).onEnded { drag in
                        let dx = drag.translation.width
                        guard abs(dx) > abs(drag.translation.height) else { return }
                        pause()
                        beat = window.adjacent(dx < 0)
                    })
                    .accessibilityLabel("Takt \(window.index + 1) bis \(indices.upperBound)")
                }
                if mode == .roll || (showKeys && !full) {
                    PianoKeys(low: music.low, high: music.high, colors: colors)
                        .frame(height: full ? 92 : 126)
                }
                if !full { transport(music) }
            } else if let url = piece.pdf {
                PDFPages(url: url).simultaneousGesture(TapGesture().onEnded { if full { controls.toggle() } })
            } else {
                ContentUnavailableView("Keine spielbaren Noten", systemImage: "music.note")
            }
        }
        .background(Color(uiColor: .secondarySystemGroupedBackground))
        .overlay(alignment: .topTrailing) {
            if full && controls {
                HStack {
                    if music != nil { playButton }
                    expandButton
                }.padding(6).background(.regularMaterial, in: Capsule()).padding(8)
            }
        }
        .navigationTitle(piece.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if music != nil && mode != .roll {
                    Button { showKeys.toggle() } label: {
                        Label(showKeys ? "Klaviatur einklappen" : "Klaviatur ausklappen",
                              systemImage: showKeys ? "keyboard.chevron.compact.down" : "pianokeys")
                    }
                }
                expandButton
            }
        }
        .toolbar(full ? .hidden : .visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .statusBarHidden(full)
        .onAppear {
            _ = Synth.shared
            if let score = piece.score() {
                let timeline = Timeline(score)
                if timeline.length > 0 { music = timeline }
            }
            mode = initial
            speed = initialSpeed
        }
        .task(id: music != nil) {
            guard let url = piece.pdf, let music, printBars.isEmpty else { return }
            preparing = true
            let worker = Task.detached(priority: .userInitiated) { PrintedScore.load(url, music) }
            printBars = await withTaskCancellationHandler(operation: { await worker.value }, onCancel: { worker.cancel() })
            preparing = false
        }
        .onChange(of: mode) { controls = true }
        .onDisappear { pause() }
        .onChange(of: phase) { if phase != .active { pause() } }
        .onReceive(clock) { tick($0) }
    }

    private var expandButton: some View {
        Button { controls = true; full.toggle() } label: {
            Image(systemName: full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .frame(width: 40, height: 40)
        }.accessibilityLabel(full ? "Vollbild verlassen" : "Vollbild")
    }

    private var playButton: some View {
        Button {
            if playing { pause() }
            else {
                if beat >= (music?.length ?? 0) { beat = 0 }
                last = Date()
                playing = true
                tick(last)
            }
        } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 24, height: 28)
        }.buttonStyle(.borderedProminent).buttonBorderShape(.circle)
            .accessibilityLabel(playing ? "Pause" : "Abspielen")
    }

    private func transport(_ music: Timeline) -> some View {
        HStack(spacing: 16) {
            Button { pause(); beat = 0 } label: { Image(systemName: "backward.end.fill") }
                .accessibilityLabel("Zum Anfang")
            playButton
            Slider(value: Binding(get: { beat }, set: { value in
                silence()
                beat = value
                last = Date()
            }), in: 0...music.length)
            Menu {
                ForEach([30, 50, 65, 75, 85, 100, 110, 125, 150], id: \.self) { value in
                    Button("\(value) %") { speed = Double(value) / 100 }
                }
            } label: {
                Label("\(Int((speed * 100).rounded())) %", systemImage: "metronome").monospacedDigit()
            }
        }.padding(.horizontal, 22).padding(.vertical, 10).background(.regularMaterial)
    }

    private func silence() {
        if sound { active.keys.forEach { Synth.shared.off($0) } }
        active = [:]
    }

    private func pause() {
        playing = false
        silence()
    }

    private func tick(_ now: Date) {
        guard playing, let music else { return }
        beat = music.advance(beat, seconds: max(0, now.timeIntervalSince(last)) * speed)
        last = now
        if beat >= music.length { pause(); return }
        var next = [Int: Double]()
        for tone in music.tones {
            if tone.start > beat { break }
            if beat < tone.end { next[tone.pitch] = tone.start }
        }
        if sound {
            for pitch in active.keys where next[pitch] == nil { Synth.shared.off(pitch) }
            for (pitch, start) in next where active[pitch] != start { Synth.shared.on(pitch) }
        }
        active = next
    }
}
