import SwiftUI
import PDFKit
import UniformTypeIdentifiers

struct Cover: View {
    let piece: Piece
    var body: some View {
        ZStack {
            Color.white
            if let url = piece.pdf, let page = PDFDocument(url: url)?.page(at: 0) {
                Image(uiImage: page.thumbnail(of: CGSize(width: 400, height: 560), for: .mediaBox))
                    .resizable().scaledToFit()
            } else {
                LinearGradient(colors: [.indigo, .purple.opacity(0.85), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "pianokeys").font(.system(size: 60)).foregroundStyle(.white)
            }
        }
        .aspectRatio(0.72, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct LibraryView: View {
    @ObservedObject var midi: Midi
    @State private var pieces: [Piece] = []
    @EnvironmentObject private var cloud: ScanService
    @State private var scan = false
    @State private var importing = false
    @State private var search = ""
    @State private var errors = ""
    @State private var digital = false
    private var filtered: [Piece] {
        pieces.filter { (!digital || $0.json != nil) && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
    }
    private var types: [UTType] {
        [.pdf, .json] + ["mid", "midi"].compactMap { UTType(filenameExtension: $0) }
    }
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            ScrollView {
                HStack {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("PIANO AI").tracking(3).font(.caption.bold()).foregroundStyle(.tint)
                        Text("\(pieces.count) Stücke · \(pieces.filter { $0.json != nil }.count) spielbar")
                            .font(.headline)
                    }
                    Spacer()
                    Picker("Filter", selection: $digital) {
                        Text("Alle").tag(false)
                        Text("Spielbar").tag(true)
                    }.pickerStyle(.segmented).frame(maxWidth: 200)
                }
                .padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18)).padding(.horizontal, 24)
                if filtered.isEmpty {
                    ContentUnavailableView {
                        Label(pieces.isEmpty ? "Dein erstes Stück" : "Keine Treffer", systemImage: "music.quarternote.3")
                    } description: {
                        Text(pieces.isEmpty ? "Importiere MIDI, PDF oder Notendaten. Über + kannst du Papiernoten scannen." : "Ändere die Suche oder den Filter.")
                    } actions: {
                        Button("Dateien importieren") { importing = true }.buttonStyle(.borderedProminent)
                    }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 20)], spacing: 24) {
                    ForEach(filtered) { piece in
                        NavigationLink {
                            PieceView(midi: midi, piece: piece)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                Cover(piece: piece).shadow(color: .black.opacity(0.14), radius: 8, y: 4)
                                Text(piece.name).font(.headline).lineLimit(1).foregroundStyle(.primary)
                                Label(piece.json == nil ? "PDF" : "Digitale Noten", systemImage: piece.json == nil ? "doc" : "waveform").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .contextMenu {
                            Button("In den Papierkorb", role: .destructive) { Store.remove(piece); reload() }
                        }
                    }
                }
                .padding(24).padding(.bottom, 76)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("Bibliothek")
            .searchable(text: $search, prompt: "Stücke suchen")
            .overlay(alignment: .bottomTrailing) {
                Menu {
                    Button("Noten einlesen · Kamera oder PDF", systemImage: "doc.viewfinder") { scan = true }
                    Button("MIDI, PDF oder JSON importieren", systemImage: "folder") { importing = true }
                } label: {
                    Image(systemName: "plus").font(.title2.bold()).foregroundStyle(.white)
                        .frame(width: 60, height: 60).background(.tint, in: Circle())
                        .shadow(color: .black.opacity(0.2), radius: 8, y: 4)
                }
                .accessibilityLabel("Stück hinzufügen")
                .padding(24)
            }
            .sheet(isPresented: $scan, onDismiss: reload) { ScanView().presentationDetents([.medium, .large]) }
            .fileImporter(isPresented: $importing, allowedContentTypes: types, allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    for url in urls {
                        do { try Store.importFile(url) }
                        catch { errors += url.lastPathComponent + " · " + error.localizedDescription + "\n" }
                    }
                }
                reload()
            }
        }
        .alert("Import fehlgeschlagen", isPresented: Binding(get: { !errors.isEmpty }, set: { if !$0 { errors = "" } })) {
            Button("OK") { errors = "" }
        } message: { Text(errors) }
        .onAppear { reload() }
        .onChange(of: cloud.revision) { reload() }
        .onChange(of: phase) { reload() }
    }

    private func reload() { pieces = Store.load() }
}
