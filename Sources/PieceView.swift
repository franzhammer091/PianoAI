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
    @State private var record = PracticeRecord()
    @State private var lesson: Lesson?
    @State private var panel = false
    @State private var feedback = [Int: Bool]()
    @State private var completed = false
    @State private var lastClick = -1
    private var practice: Bool { record.options.enabled }
    private var storageKey: String { "practice." + piece.name }
    @State private var active = [Int: Double]()
    @State private var last = Date()
    private let clock = Timer.publish(every: 1.0 / 40, on: .main, in: .common).autoconnect()

    private var colors: [Int: UIColor] {
        var result = [Int: UIColor]()
        if practice {
            for pitch in lesson?.target ?? [] { result[pitch] = .systemBlue }
            for pitch in lesson?.accepted ?? [] { result[pitch] = .systemGreen }
            for (pitch, correct) in feedback { result[pitch] = correct ? .systemGreen : .systemRed }
            return result
        }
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
                        beat = min(lesson?.end ?? music.length, max(lesson?.start ?? 0, window.adjacent(dx < 0)))
                        lesson?.seek(beat)
                    })
                    .accessibilityLabel("Takt \(window.index + 1) bis \(indices.upperBound)")
                }
                if practice && !full { progress }
                if practice || mode == .roll || (showKeys && !full) {
                    PianoKeys(low: music.low, high: music.high, colors: colors) { pitch, down in
                        if down { press(pitch) } else { feedback[pitch] = nil }
                    }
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
                if music != nil {
                    Button { pause(); panel = true } label: { Label("Üben", systemImage: "graduationcap.fill") }
                }
                if music != nil && mode != .roll && !practice {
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
                if timeline.length > 0 && music == nil {
                    music = timeline
                    record.options.last = timeline.bars.count
                    if let data = UserDefaults.standard.data(forKey: storageKey),
                       let saved = try? JSONDecoder().decode(PracticeRecord.self, from: data),
                       saved.options.first >= 1, saved.options.last >= saved.options.first,
                       saved.options.last <= timeline.bars.count {
                        record = saved
                        speed = saved.speed
                        beat = min(saved.beat, timeline.length)
                    } else { speed = initialSpeed }
                    lesson = Lesson(timeline, record.options, at: beat)
                }
            }
            mode = initial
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
        .sheet(isPresented: $panel) {
            if let music {
                PracticePanel(music: music, record: record, apply: { options, restart in
                    record.options = options
                    if restart { beat = music.bars[options.first-1] }
                    lesson = Lesson(music, options, at: beat)
                    if options.enabled && mode == .page && piece.pdf != nil { mode = .two }
                    begin()
                }, options: record.options)
            }
        }
        .onReceive(midi.presses) { pitch in press(pitch) }
        .onChange(of: midi.held) { old, new in
            for pitch in old.subtracting(new) { feedback[pitch] = nil }
        }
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
            else { begin() }
        } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill").frame(width: 24, height: 28)
        }.buttonStyle(.borderedProminent).buttonBorderShape(.circle)
            .accessibilityLabel(playing ? "Pause" : "Abspielen")
    }

    private func transport(_ music: Timeline) -> some View {
        HStack(spacing: 16) {
            Button { pause(); beat = lesson?.start ?? 0; lesson?.seek(beat); completed = false } label: { Image(systemName: "backward.end.fill") }
                .accessibilityLabel("Zum Anfang")
            playButton
            Slider(value: Binding(get: { beat }, set: { value in
                silence()
                beat = value
                lesson?.seek(value)
                feedback.removeAll()
                last = Date()
            }), in: (lesson?.start ?? 0)...(lesson?.end ?? music.length))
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

    private var progress: some View {
        HStack {
            let needed = (lesson?.target ?? []).subtracting(lesson?.accepted ?? [])
            Image(systemName: completed ? "checkmark.circle.fill" : "graduationcap.fill")
            Text(completed ? "Abschnitt geschafft" : needed.isEmpty ? record.options.hand.rawValue :
                 needed.sorted().map(Midi.name).joined(separator: " + ")).lineLimit(1)
            Spacer()
            Label(record.accuracy, systemImage: "checkmark.circle").foregroundStyle(.green)
            Label(String(record.errors), systemImage: "xmark.circle").foregroundStyle(.red)
        }.font(.subheadline.bold()).monospacedDigit().padding(.horizontal).padding(.vertical, 7)
    }

    private func press(_ pitch: Int) {
        guard playing, practice, let correct = lesson?.press(pitch) else { return }
        feedback[pitch] = correct
        if correct { record.correct += 1 } else { record.errors += 1 }
        if lesson?.waiting == false { last = Date() }
    }

    private func begin() {
        guard let exercise = lesson else { return }
        if beat < exercise.start || beat >= exercise.end {
            beat = exercise.start
            lesson?.seek(beat)
        }
        completed = false
        lastClick = -1
        last = Date()
        playing = true
        tick(last)
    }

    private func save() {
        guard music != nil else { return }
        record.beat = beat
        record.speed = speed
        if let data = try? JSONEncoder().encode(record) { UserDefaults.standard.set(data, forKey: storageKey) }
    }

    private func pause() {
        playing = false
        feedback.removeAll()
        silence()
        save()
    }

    private func tick(_ now: Date) {
        guard playing, let music else { return }
        if practice && lesson?.waiting == true { last = now; return }
        let position = music.advance(beat, seconds: max(0, now.timeIntervalSince(last)) * speed)
        beat = practice ? (lesson?.advance(to: position) ?? position) : position
        last = now
        if beat >= (lesson?.end ?? music.length) {
            if practice { record.rounds += 1 }
            if record.options.loop, let start = lesson?.start {
                silence()
                beat = start
                lesson?.seek(start)
                lastClick = -1
                save()
                return
            }
            completed = true
            pause()
            return
        }
        if record.options.click && lastClick != Int(beat) {
            lastClick = Int(beat)
            Synth.shared.click()
        }
        var next = [Int: Double]()
        for tone in music.tones {
            if tone.start > beat { break }
            if practice && record.options.hand.includes(tone) { continue }
            if beat < tone.end { next[tone.pitch] = tone.start }
        }
        if sound {
            if practice {
            for pitch in lesson?.target ?? [] { result[pitch] = .systemBlue }
            for pitch in lesson?.accepted ?? [] { result[pitch] = .systemGreen }
            for (pitch, correct) in feedback { result[pitch] = correct ? .systemGreen : .systemRed }
            return result
        }
        for pitch in active.keys where next[pitch] == nil { Synth.shared.off(pitch) }
            for (pitch, start) in next where active[pitch] != start { Synth.shared.on(pitch) }
        }
        active = next
    }
}
