import SwiftUI

enum DisplayMode: String, CaseIterable, Identifiable {
    case roll = "Fallende Noten", two = "2 Zeilen", five = "5 Zeilen", page = "Ganze Seite", pdf = "Original"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .roll: return "pianokeys"
        case .two: return "rectangle.split.1x2"
        case .five: return "text.justify"
        case .page: return "music.note.list"
        case .pdf: return "doc.richtext"
        }
    }
}

struct ContentView: View {
    @StateObject private var midi = Midi()
    @AppStorage("light") private var light = false
    @AppStorage("mint") private var mint = false

    var body: some View {
        TabView {
            LibraryView(midi: midi)
                .tabItem { Label("Bibliothek", systemImage: "books.vertical") }
            NavigationStack { ScanView().navigationTitle("Noten einlesen") }
                .tabItem { Label("Einlesen", systemImage: "doc.viewfinder") }
            FreePlayView(midi: midi)
                .tabItem { Label("Klavier", systemImage: "pianokeys") }
            Preferences(midi: midi)
                .tabItem { Label("Einstellungen", systemImage: "gearshape") }
        }
        .tint(mint ? .teal : .indigo)
        .preferredColorScheme(light ? .light : .dark)
    }
}

struct Preferences: View {
    @ObservedObject var midi: Midi
    @AppStorage("light") private var light = false
    @AppStorage("mint") private var mint = false
    @AppStorage("keys") private var keys = true
    @AppStorage("labels") private var labels = false
    @AppStorage("speed") private var speed = 1.0
    @AppStorage("mode") private var mode = DisplayMode.page
    @AppStorage("sound") private var sound = true

    var body: some View {
        NavigationStack {
            Form {
                Section("Darstellung") {
                    Toggle("Helles Design", isOn: $light)
                    Toggle("Türkis als Akzentfarbe", isOn: $mint)
                    Picker("Startansicht", selection: $mode) {
                        ForEach(DisplayMode.allCases) { item in
                            Label(item.rawValue, systemImage: item.icon).tag(item)
                        }
                    }
                    Toggle("Klaviatur unter der Partitur", isOn: $keys)
                    Toggle("Tonnamen bei fallenden Noten", isOn: $labels)
                }
                Section("Üben") {
                    Toggle("Klavierklang bei Wiedergabe", isOn: $sound)
                    Stepper("Starttempo · \(Int((speed * 100).rounded())) %", value: $speed, in: 0.3...1.5, step: 0.05)
                    Label(midi.devices.joined(separator: ", ").isEmpty ? "Kein MIDI-Gerät verbunden" :
                            midi.devices.joined(separator: ", "), systemImage: "cable.connector")
                }
                Section("Piano AI · 1.0") {
                    Text("MIDI-Dateien bleiben auf diesem iPad. Für die Erkennung werden Scans und PDFs aus „Einlesen“ an dein PianoScan-Repository gesendet.")
                    Text("Notenschrift Bravura · Steinberg Media Technologies · SIL Open Font License 1.1")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Einstellungen")
        }
    }
}
