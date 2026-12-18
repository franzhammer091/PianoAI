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

    init() {
        MIDIClientCreateWithBlock("PianoAI" as CFString, &client) { [weak self] _ in
            DispatchQueue.main.async { self?.connect() }
        }
        MIDIInputPortCreateWithProtocol(client, "Eingang" as CFString, ._1_0, &port) { [weak self] list, _ in
            self?.read(list)
        }
        connect()
    }

    func connect() {
        var names: [String] = []
        let count: Int = MIDIGetNumberOfSources()
        for index in 0..<count {
            let source: MIDIEndpointRef = MIDIGetSource(index)
            MIDIPortConnectSource(port, source, nil)
            var name: Unmanaged<CFString>?
            MIDIObjectGetStringProperty(source, kMIDIPropertyDisplayName, &name)
            if let value = name?.takeRetainedValue() {
                names.append(value as String)
            }
        }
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
