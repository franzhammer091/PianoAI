import SwiftUI

struct ContentView: View {
    @StateObject private var midi = Midi()

    private var deviceText: String {
        if midi.devices.isEmpty { return "Kein Klavier gefunden" }
        return midi.devices.joined(separator: ", ")
    }

    private var heldText: String {
        if midi.held.isEmpty { return "Drücke eine Taste" }
        let names: [String] = midi.held.sorted().map { Midi.name($0) }
        return names.joined(separator: "  ")
    }

    var body: some View {
        VStack(spacing: 24) {
            Text("Klaviertest").font(.largeTitle.bold())
            Label(deviceText, systemImage: "pianokeys")
                .foregroundStyle(midi.devices.isEmpty ? Color.red : Color.green)
            Text(midi.last).font(.system(size: 96, weight: .bold, design: .rounded))
            Text(heldText).font(.title2).foregroundStyle(.secondary)
            Button("Neu suchen") { midi.connect() }.buttonStyle(.borderedProminent)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
    }
}
