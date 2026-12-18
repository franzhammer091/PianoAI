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

let drills = Timeline(Score(tempo_bpm: 120, notes: [
    Note(pitch: 48, start: "0", duration: "5"),
    Note(pitch: 60, start: "0", duration: "1/2"),
    Note(pitch: 64, start: "0", duration: "1/2"),
    Note(pitch: 60, start: "1/2", duration: "1/2"),
    Note(pitch: 67, start: "2", duration: "2"),
    Note(pitch: 72, start: "6", duration: "1")
]))
let options = PracticeOptions(enabled: true, hand: .right, loop: true, last: 2)
var lesson = Lesson(drills, options, at: 0)
precondition(lesson.advance(to: 0.2) == 0 && lesson.target == [60,64])
precondition(lesson.press(48) == false && lesson.press(60) == true)
precondition(lesson.press(60) == nil && lesson.waiting)
precondition(lesson.press(64) == true && !lesson.waiting)
precondition(lesson.advance(to: 1.1) == 0.5 && lesson.waiting)
precondition(lesson.press(60) == true && lesson.advance(to: 2.2) == 2)
lesson.seek(4)
precondition(lesson.advance(to: 5.5) == 5.5 && !lesson.waiting)
precondition(lesson.advance(to: 7) == 6 && lesson.target == [72])
let leftOnly = PracticeOptions(enabled: true, hand: .left, first: 1, last: 1)
var bass = Lesson(drills, leftOnly, at: 0)
precondition(bass.end == 4 && bass.advance(to: 2) == 0 && bass.target == [48])
precondition(bass.press(48) == true && bass.advance(to: 5) == 4)
bass.seek(0)
precondition(bass.advance(to: 0) == 0 && bass.waiting)
let rests = drills.rests(in: 0)
precondition(rests.count == 1 && rests[0].time == 1 && !rests[0].left)
precondition(drills.rests(in: 1).contains { $0.left && $0.time == 5 })
precondition(drills.written(in: 0).contains { $0.continues })
precondition(drills.written(in: 1).contains { $0.carried })
precondition(drills.written(in: 0).contains { $0.beamNext == 0.5 })
let history = PracticeRecord(options: options, beat: 2, correct: 3, errors: 1)
let restored = try JSONDecoder().decode(PracticeRecord.self, from: JSONEncoder().encode(history))
precondition(restored.accuracy == "75 %" && restored.options.loop && restored.beat == 2)
print("Chords, repeated notes, selection, loop, rests, ties, beams and progress passed")
var ending = MIDIFile(Data(single + track([0,144,60,90,96,128,60,0,131,0,176,64,0])))
let endingScore = try ending.decode()
let withSilence = Timeline(endingScore)
precondition(withSilence.length == 5 && withSilence.rests(in: 1).count == 2)

let piano = PianoDestination(id: "p", name: "Piano", endpoint: 1, hardware: true, paired: true)
let other = PianoDestination(id: "o", name: "Other", endpoint: 2, hardware: true, paired: false)
let virtual = PianoDestination(id: "v", name: "Virtual", endpoint: 3, hardware: false, paired: false)
precondition(PianoDestination.select("auto", from: [virtual, other, piano])?.id == "p")
precondition(PianoDestination.select("auto", from: [virtual]) == nil)
precondition(PianoDestination.select("ipad", from: [piano]) == nil)
precondition(PianoDestination.select("p", from: [other]) == nil)
precondition(PianoDestination.select("v", from: [piano, virtual])?.id == "v")
var output = NoteOutput()
precondition(output.change(60, down: true, owner: .playback) == [true])
precondition(output.change(60, down: true, owner: .keyboard) == [false, true])
precondition(output.change(60, down: false, owner: .playback).isEmpty)
precondition(output.change(60, down: false, owner: .keyboard) == [false])
precondition(output.pitches.isEmpty && NoteOutput.word(60, down: true) == 0x20903c50)
precondition(NoteOutput.word(60, down: false) == 0x20803c00)
print("Output selection, fallback, overlapping keys and MIDI messages passed")

let scanClient = ScanRequest(owner: " pianist ", token: " example\n")!
let document = Data("%PDF-1.7".utf8)
let upload = try scanClient.upload(job: "abc", name: "Für Elise #1 ? 50%", bpm: 95, pdf: document)
precondition(upload.httpMethod == "PUT")
precondition(upload.url?.path == "/repos/pianist/PianoScan/contents/in/abc__95__Für Elise #1 ? 50%.pdf")
precondition(upload.url?.query == nil && upload.url?.fragment == nil)
let body = try JSONDecoder().decode([String:String].self, from: upload.httpBody!)
precondition(Data(base64Encoded: body["content"]!) == document)
precondition(scanClient.request("out/abc.score.json").url?.path.hasSuffix("/out/abc.score.json") == true)
precondition(ScanRequest(owner: "bad/name", token: "example") == nil)
print("PianoScan path, PDF encoding, credentials and result lookup passed")
