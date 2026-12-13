import SwiftUI

struct ContentView: View {
    @StateObject private var midi = Midi()

    var body: some View {
        TabView {
            LibraryView(midi: midi)
                .tabItem { Label("Bibliothek", systemImage: "books.vertical") }
            ScanView()
                .tabItem { Label("Einlesen", systemImage: "doc.viewfinder") }
            FreePlayView(midi: midi)
                .tabItem { Label("Klavier", systemImage: "pianokeys") }
        }
        .tint(Color(red: 0.55, green: 0.49, blue: 0.96))
        .preferredColorScheme(.dark)
    }
}
