import Foundation

struct PianoDestination: Identifiable {
    let id: String
    let name: String
    let endpoint: UInt32
    let hardware: Bool
    let paired: Bool

    static func select(_ preference: String, from devices: [Self]) -> Self? {
        if preference == "ipad" { return nil }
        if preference != "auto" { return devices.first { $0.id == preference } }
        return devices.first(where: { $0.paired }) ?? devices.first(where: { $0.hardware })
    }
}

enum NoteOwner: Hashable {
    case playback, keyboard, test
}

struct NoteOutput {
    private var owners = [Int: Set<NoteOwner>]()
    var pitches: [Int] { Array(owners.keys) }

    mutating func change(_ pitch: Int, down: Bool, owner: NoteOwner) -> [Bool] {
        guard (0...127).contains(pitch) else { return [] }
        if down {
            let repeatAttack = owners[pitch] != nil
            owners[pitch, default: []].insert(owner)
            return repeatAttack ? [false, true] : [true]
        }
        guard owners[pitch]?.remove(owner) != nil, owners[pitch]?.isEmpty == true else { return [] }
        owners[pitch] = nil
        return [false]
    }

    static func word(_ pitch: Int, down: Bool) -> UInt32 {
        // MIDI 1.0 channel voice, group 0, channel 1.
        (down ? 0x20900050 : 0x20800000) | (UInt32(pitch) << 8)
    }
}
