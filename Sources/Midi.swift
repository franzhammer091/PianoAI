import Foundation
import CoreMIDI
import Combine

/// Lauscht an allen MIDI-Eingängen und merkt sich die gedrückten Tasten.
final class Midi: ObservableObject {
    let presses = PassthroughSubject<Int, Never>()
    @Published var devices: [String] = []
    @Published var held: Set<Int> = []
    @Published var last: String = "Noch keine Taste"
    private var client = MIDIClientRef()
    private var port = MIDIPortRef()
    private var outputPort = MIDIPortRef()
    private var notes = NoteOutput()
    private var sources = Set<MIDIEndpointRef>()
    @Published private(set) var outputs = [PianoDestination]()
    @Published private(set) var destination: PianoDestination?
    @Published private(set) var outputError: String?
    @Published var preference = UserDefaults.standard.string(forKey: "pianoOutput") ?? "auto" {
        didSet {
            UserDefaults.standard.set(preference, forKey: "pianoOutput")
            chooseOutput()
        }
    }

    private func chooseOutput() {
        let next = PianoDestination.select(preference, from: outputs)
        let changed = next?.endpoint != destination?.endpoint
        let playing = notes.pitches
        if changed {
            for pitch in playing { send(pitch, down: false) }
            outputError = nil
        }
        destination = next
        if changed {
            for pitch in playing { send(pitch, down: true) }
        }
    }

    private func send(_ pitch: Int, down: Bool) {
        guard let destination else {
            if down { Synth.shared.on(pitch) } else { Synth.shared.off(pitch) }
            return
        }
        var events = MIDIEventList()
        var word = NoteOutput.word(pitch, down: down)
        let status = withUnsafeMutablePointer(to: &events) { list -> OSStatus in
            let packet = MIDIEventListInit(list, ._1_0)
            guard MIDIEventListAdd(list, numericCast(MemoryLayout<MIDIEventList>.size), packet, 0, 1, &word) != nil else { return -1 }
            return MIDISendEventList(outputPort, destination.endpoint, list)
        }
        if status != 0 { outputError = "MIDI-Ausgabe fehlgeschlagen (\(status)). Verbindung prüfen." }
        else if outputError != nil { outputError = nil }
    }

    func play(_ pitch: Int, down: Bool, owner: NoteOwner = .playback) {
        for event in notes.change(pitch, down: down, owner: owner) { send(pitch, down: event) }
    }

    func silence() {
        for pitch in notes.pitches { send(pitch, down: false) }
        notes = NoteOutput()
    }

    private var testID = UUID()
    func testOutput() {
        let id = UUID()
        testID = id
        play(60, down: true, owner: .test)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.testID == id else { return }
            self.play(60, down: false, owner: .test)
        }
    }

    init() {
        MIDIClientCreateWithBlock("PianoAI" as CFString, &client) { [weak self] _ in
            DispatchQueue.main.async { self?.connect() }
        }
        MIDIOutputPortCreate(client, "Klavier" as CFString, &outputPort)
        MIDIInputPortCreateWithProtocol(client, "Eingang" as CFString, ._1_0, &port) { [weak self] list, _ in
            self?.read(list)
        }
        connect()
    }

    func connect() {
        var names: [String] = []
        var entities = Set<MIDIEntityRef>()
        var current = Set<MIDIEndpointRef>()
        let count: Int = MIDIGetNumberOfSources()
        for index in 0..<count {
            let source: MIDIEndpointRef = MIDIGetSource(index)
            current.insert(source)
            if !sources.contains(source) { MIDIPortConnectSource(port, source, nil) }
            var entity = MIDIEntityRef()
            if MIDIEndpointGetEntity(source, &entity) == 0 && entity != 0 { entities.insert(entity) }
            var name: Unmanaged<CFString>?
            MIDIObjectGetStringProperty(source, kMIDIPropertyDisplayName, &name)
            if let value = name?.takeRetainedValue() {
                names.append(value as String)
            }
        }
        if !sources.subtracting(current).isEmpty { held = [] }
        sources = current
        outputs = (0..<MIDIGetNumberOfDestinations()).compactMap { index -> PianoDestination? in
            let endpoint = MIDIGetDestination(index)
            var offline: Int32 = 0
            MIDIObjectGetIntegerProperty(endpoint, kMIDIPropertyOffline, &offline)
            guard endpoint != 0, offline == 0 else { return nil }
            var name: Unmanaged<CFString>?
            MIDIObjectGetStringProperty(endpoint, kMIDIPropertyDisplayName, &name)
            let label = name?.takeRetainedValue() as String? ?? "MIDI \(index + 1)"
            var uid: Int32 = 0
            MIDIObjectGetIntegerProperty(endpoint, kMIDIPropertyUniqueID, &uid)
            var entity = MIDIEntityRef()
            MIDIEndpointGetEntity(endpoint, &entity)
            return PianoDestination(id: uid == 0 ? "port-\(endpoint)" : "uid-\(uid)", name: label,
                                    endpoint: endpoint, hardware: entity != 0, paired: entities.contains(entity))
        }
        chooseOutput()
        devices = names
        if names.isEmpty { held = [] }
    }

    private func read(_ list: UnsafePointer<MIDIEventList>) {
        for packet in list.unsafeSequence() {
            let count: Int = Int(packet.pointee.wordCount)
            withUnsafeBytes(of: packet.pointee.words) { raw in
                let words = raw.bindMemory(to: UInt32.self)
                for i in 0..<min(count, words.count) {
                    handle(words[i])
                }
            }
        }
    }

    private func handle(_ word: UInt32) {
        if word >> 28 != 2 { return }
        let status: UInt32 = (word >> 20) & 0xF
        if status != 8 && status != 9 { return }
        let note: Int = Int((word >> 8) & 0x7F)
        let velocity: UInt32 = word & 0x7F
        DispatchQueue.main.async {
            if status == 9 && velocity > 0 {
                self.held.insert(note)
                self.presses.send(note)
                self.last = Midi.name(note)
            } else {
                self.held.remove(note)
            }
        }
    }

    static func name(_ note: Int) -> String {
        let names: [String] = ["C", "Cis", "D", "Dis", "E", "F", "Fis", "G", "Gis", "A", "Ais", "H"]
        let pitch: String = names[note % 12]
        let octave: Int = note / 12 - 1
        return pitch + String(octave)
    }
}
