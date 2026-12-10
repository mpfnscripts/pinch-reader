import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: Library
    @State private var showImporter = false
    @State private var showSettings = false
    @State private var openBook: Book?

    private let columns = [GridItem(.adaptive(minimum: 105, maximum: 170), spacing: 16)]

    private var importTypes: [UTType] {
        [UTType.pdf, .cbz, .zip] + [UTType(filenameExtension: "cbz")].compactMap { $0 }
    }

    var body: some View {
        NavigationStack {
            Group {
                if library.books.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 22) {
                            ForEach(library.books) { book in
                                Button { openBook = book } label: {
                                    BookCell(book: book)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        library.delete(book)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .padding()
                    }
                    .refreshable { library.reload() }
                }
            }
            .navigationTitle("Library")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showImporter = true } label: { Image(systemName: "plus") }
                }
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: importTypes,
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                library.importFiles(urls)
            }
        }
        .fullScreenCover(item: $openBook, onDismiss: { library.reload() }) { book in
            ReaderView(item: .local(book))
        }
        .sheet(isPresented: $showSettings) { ReaderSettingsView() }
        .onAppear { library.reload() }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "books.vertical")
                .font(.system(size: 56))
                .foregroundColor(.secondary)
            Text("No books yet")
                .font(.title2.bold())
            Text("Tap + to import PDF or CBZ files. You can also drop them into the Pinch Reader folder in the Files app, then pull down here to refresh.")
                .multilineTextAlignment(.center)
                .foregroundColor(.secondary)
            Button { showImporter = true } label: {
                Label("Import books", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            Button("Refresh") { library.reload() }
                .font(.footnote)
        }
        .padding(32)
    }
}

struct BookCell: View {
    let book: Book
    @State private var cover: UIImage?

    private var progressText: String {
        let defaults = UserDefaults.standard
        let pages = defaults.integer(forKey: ReaderModel.pageCountKey(for: book))
        guard pages > 0 else { return book.isPDF ? "PDF" : "CBZ" }
        let page = defaults.integer(forKey: ReaderModel.progressKey(for: book)) + 1
        return "\(page) / \(pages)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color(white: 0.14)
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay {
                    if let cover {
                        Image(uiImage: cover)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Image(systemName: book.isPDF ? "doc.richtext" : "book.closed")
                            .font(.largeTitle)
                            .foregroundColor(.secondary)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
            Text(book.title)
                .font(.caption.weight(.medium))
                .lineLimit(2)
                .foregroundColor(.primary)
            Text(progressText)
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .task(id: book.id) {
            cover = await CoverCache.shared.cover(for: book)
        }
    }
}
