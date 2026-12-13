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
                Image(systemName: "music.note.list").font(.system(size: 50)).foregroundStyle(.gray)
            }
        }
        .aspectRatio(0.72, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

struct LibraryView: View {
    @ObservedObject var midi: Midi
    @State private var pieces: [Piece] = []
    @State private var importing = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            ScrollView {
                if pieces.isEmpty {
                    Text("Noch keine Stücke. Tippe oben auf + und wähle PDF und .score.json.")
                        .foregroundStyle(.secondary).padding(60)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 20)], spacing: 24) {
                    ForEach(pieces) { piece in
                        NavigationLink {
                            PieceView(midi: midi, piece: piece)
                        } label: {
                            VStack {
                                Cover(piece: piece)
                                Text(piece.name).font(.headline).lineLimit(1).foregroundStyle(.primary)
                                Text(piece.json == nil ? "nur PDF" : "mit Tönen").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .contextMenu {
                            Button("In den Papierkorb", role: .destructive) { Store.remove(piece); reload() }
                        }
                    }
                }
                .padding(24)
            }
            .navigationTitle("Meine Bibliothek")
            .toolbar {
                Button { importing = true } label: { Image(systemName: "plus") }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .json], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { urls.forEach { Store.add($0) } }
                reload()
            }
        }
        .onAppear { reload() }
        .onChange(of: phase) { reload() }
    }

    private func reload() { pieces = Store.load() }
}
