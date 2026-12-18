import SwiftUI

enum DisplayMode: String, CaseIterable, Identifiable {
    case roll = "Fallende Noten", two = "2 Takte", five = "5 Takte", page = "Ganze Seite"
    var id: String { rawValue }
    var count: Int { self == .two ? 2 : self == .five ? 5 : 18 }
    var icon: String {
        switch self {
        case .roll: return "pianokeys"
        case .two: return "rectangle.split.1x2"
        case .five: return "text.justify"
        case .page: return "music.note.list"
        }
    }
}

struct ContentView: View {
    @Environment(\.scenePhase) private var phase
    @StateObject private var cloud = ScanService()
    @StateObject private var midi = Midi()
    @AppStorage("light") private var light = false
    @AppStorage("mint") private var mint = false

    var body: some View {
        TabView {
            LibraryView(midi: midi)
                .tabItem { Label("Bibliothek", systemImage: "books.vertical") }
            FreePlayView(midi: midi)
                .tabItem { Label("Klavier", systemImage: "pianokeys") }
            Preferences(midi: midi)
                .tabItem { Label("Einstellungen", systemImage: "gearshape") }
        }
        .environmentObject(cloud)
        .alert("Upload fehlgeschlagen", isPresented: Binding(get: { !cloud.failures.isEmpty }, set: { if !$0 { cloud.failures.removeAll() } })) {
            Button("OK") { cloud.failures.removeAll() }
        } message: {
            Text(cloud.failures.joined(separator: "\n") + "\nHalte die PDF in der Bibliothek gedrückt und wähle „An PianoScan senden“, um es erneut zu versuchen.")
        }
        .onChange(of: phase) { if phase == .active { midi.connect() } else { midi.silence() } }
        .safeAreaInset(edge: .top, alignment: .leading, spacing: 0) {
            if let message = cloud.banner {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(message).font(.subheadline.weight(.medium)).lineLimit(1)
                }
                .padding(.horizontal, 16).padding(.vertical, 9)
                .background(.regularMaterial, in: Capsule())
                .padding(.leading, 14)
            }
        }
        .task {
            while !Task.isCancelled {
                await cloud.check()
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .tint(mint ? .teal : .indigo)
        .preferredColorScheme(light ? .light : .dark)
    }
}

struct Preferences: View {
    @EnvironmentObject private var cloud: ScanService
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
                Section("Tonausgabe") {
                    Picker("Ausgabe", selection: $midi.preference) {
                        Text("Automatisch").tag("auto")
                        Text("iPad").tag("ipad")
                        ForEach(midi.outputs) { output in Text(output.name).tag(output.id) }
                        if !["auto", "ipad"].contains(midi.preference) && midi.destination == nil {
                            Text("Gerät getrennt").tag(midi.preference)
                        }
                    }
                    LabeledContent("Aktiv", value: midi.destination?.name ?? "iPad")
                    Button("Testton spielen", systemImage: "speaker.wave.2") { midi.testOutput() }
                    if let error = midi.outputError {
                        Text(error).foregroundStyle(.red)
                    } else if midi.destination == nil && midi.preference != "ipad" {
                        Text("Kein passender Ausgang. Verbinde dein Klavier per USB-MIDI oder Bluetooth-MIDI. Bis dahin spielt das iPad.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section("Üben") {
                    Toggle("Klavierklang bei Wiedergabe", isOn: $sound)
                    Stepper("Starttempo · \(Int((speed * 100).rounded())) %", value: $speed, in: 0.3...1.5, step: 0.05)
                    Label(midi.devices.joined(separator: ", ").isEmpty ? "Kein MIDI-Gerät verbunden" :
                            midi.devices.joined(separator: ", "), systemImage: "cable.connector")
                }
                Section("GitHub · PianoScan") {
                    TextField("GitHub-Benutzername", text: $cloud.owner)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                    SecureField("Schlüssel (Token)", text: $cloud.token)
                }
                Section("Piano AI · 1.2.2") {
                    Text("MIDI-Dateien bleiben auf diesem iPad. Für die Erkennung werden Scans und PDFs aus „Noten einlesen“ an dein PianoScan-Repository gesendet.")
                    Text("Notenschrift Bravura · Steinberg Media Technologies · SIL Open Font License 1.1")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Status") {
                    Text(cloud.status)
                    ForEach(Array(cloud.pending.enumerated()), id: \.offset) { entry in
                        Label(entry.element, systemImage: "clock")
                    }
                }
            }
            .navigationTitle("Einstellungen")
        }
    }
}
