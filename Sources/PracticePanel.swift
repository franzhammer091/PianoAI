import SwiftUI

struct PracticePanel: View {
    let music: Timeline
    let record: PracticeRecord
    let apply: (PracticeOptions, Bool) -> Void
    @State var options: PracticeOptions
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Auf richtige Tasten warten", isOn: $options.enabled)
                    Picker("Hand", selection: $options.hand) {
                        ForEach(PracticeHand.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).disabled(!options.enabled)
                } footer: {
                    Text("Spiele die blauen Tasten auf dem Bildschirm oder per MIDI. Akkorde kannst du auch Ton für Ton spielen. Die andere Hand wird begleitet.")
                }
                Section("Abschnitt") {
                    Stepper("Erster Takt · \(options.first)", value: $options.first, in: 1...options.last)
                    Stepper("Letzter Takt · \(options.last)", value: $options.last, in: options.first...music.bars.count)
                    Button("Ganzes Stück") { options.first = 1; options.last = music.bars.count }
                    Toggle("Abschnitt wiederholen", isOn: $options.loop)
                    Toggle("Metronom", isOn: $options.click)
                }
                Section("Dein Fortschritt · dieses Stück") {
                    LabeledContent("Trefferquote", value: record.accuracy)
                    LabeledContent("Richtige Tasten", value: String(record.correct))
                    LabeledContent("Fehler", value: String(record.errors))
                    LabeledContent("Durchgänge", value: String(record.rounds))
                }
                let exercise = Lesson(music, options, at: 0)
                if options.enabled && exercise.chords.isEmpty {
                    Text("Keine Noten für diese Hand im Abschnitt. Wähle eine andere Hand oder andere Takte.")
                } else {
                    Button(options.enabled ? "Übung starten" : "Vorspielen") {
                        apply(options, true)
                        dismiss()
                    }.buttonStyle(.borderedProminent)
                    if record.beat > exercise.start && record.beat < exercise.end {
                        Button("An letzter Position fortsetzen") {
                            apply(options, false)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Üben")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Schließen") { dismiss() } }
        }
    }
}
