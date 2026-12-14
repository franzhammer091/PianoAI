import Foundation

let header: [UInt8] = [77,84,104,100,0,0,0,6,0,1,0,2,0,96]
func track(_ events: [UInt8]) -> [UInt8] {
    [77,84,114,107,0,0,0,UInt8(events.count+4)] + events + [0,255,47,0]
}
let tempo = track([0,255,81,3,7,161,32,96,255,81,3,15,66,64])
let notes = track([0,144,60,90,0,64,88,96,60,0,96,64,0])
let file = Data(header + tempo + notes)
var reader = MIDIFile(file)
let score = try reader.decode()
let encoded = try JSONEncoder().encode(score)
let music = Timeline(try JSONDecoder().decode(Score.self, from: encoded))
precondition(music.tones.count == 2 && music.length == 2)
precondition(music.advance(0, seconds: 1) == 1.5)
precondition(music.advance(1, seconds: 0.25) == 1.25)
var single = header
single[9] = 0
single[11] = 1
var simple = MIDIFile(Data(single + track([0,144,67,90,129,64,128,67,0])))
let one = try simple.decode()
precondition(one.notes.first?.end == 2)
for count in 0..<file.count {
    var truncated = MIDIFile(file.prefix(count))
    precondition((try? truncated.decode()) == nil)
}
print("MIDI 0/1, running status, note off, tempo changes, JSON and truncation checks passed")
for path in CommandLine.arguments.dropFirst() {
    let source = try Data(contentsOf: URL(fileURLWithPath: path))
    let parsed = try JSONDecoder().decode(Score.self, from: source)
    let result = Timeline(parsed)
    precondition(!result.tones.isEmpty && result.length > 0)
    print(path, result.tones.count, "notes")
}

let long = Note(pitch: 60, start: "0", duration: "17")
let pickup = Timeline(Score(tempo_bpm: 90, notes: [long], measure_starts: ["0","1","4","7","10","13","16"]))
let two = MeasureWindow(pickup, 3.9, 2)
precondition(two.start == 0 && two.end == 4 && two.adjacent(true) == 4)
let five = MeasureWindow(pickup, 13, 5)
precondition(five.start == 13 && five.end == 17 && five.adjacent(false) == 0)
var waltz = MIDIFile(Data(single + track([0,255,88,4,3,2,24,8,0,144,60,90,134,0,128,60,0])))
let waltzScore = try waltz.decode()
precondition(Timeline(waltzScore).bars == [0,3,6])
print("Pickup, partial page and MIDI 3/4 checks passed")
