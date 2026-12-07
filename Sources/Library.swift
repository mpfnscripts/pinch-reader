import Foundation
import UniformTypeIdentifiers

struct Book: Identifiable, Hashable {
    let url: URL

    var id: String { url.lastPathComponent }
    var title: String { url.deletingPathExtension().lastPathComponent }
    var isPDF: Bool { url.pathExtension.lowercased() == "pdf" }
}

extension UTType {
    static let cbz = UTType(importedAs: "com.mpfnscripts.gesturereader.cbz", conformingTo: .zip)
}

/// Books live directly in the app's Documents folder, so they also show up
/// in the Files app under "On My iPhone › Pinch Reader".
final class Library: ObservableObject {
    @Published private(set) var books: [Book] = []

    static let supportedExtensions: Set<String> = ["pdf", "cbz", "zip"]
    let folder: URL

    init() {
        folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        reload()
    }

    func reload() {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        books = urls
            .filter { Self.supportedExtensions.contains($0.pathExtension.lowercased()) }
            .map { Book(url: $0) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    @discardableResult
    func importFiles(_ urls: [URL]) -> Int {
        let fm = FileManager.default
        var imported = 0
        for source in urls where Self.supportedExtensions.contains(source.pathExtension.lowercased()) {
            let scoped = source.startAccessingSecurityScopedResource()
            defer { if scoped { source.stopAccessingSecurityScopedResource() } }

            let destination = folder.appendingPathComponent(source.lastPathComponent)
            if source.standardizedFileURL == destination.standardizedFileURL { continue }
            try? fm.removeItem(at: destination)
            do {
                try fm.copyItem(at: source, to: destination)
                imported += 1
            } catch {
                print("Import failed for \(source.lastPathComponent): \(error)")
            }
        }
        // Files opened from other apps land in Documents/Inbox; we've copied them, so clear it.
        try? fm.removeItem(at: folder.appendingPathComponent("Inbox"))
        reload()
        return imported
    }

    func delete(_ book: Book) {
        try? FileManager.default.removeItem(at: book.url)
        UserDefaults.standard.removeObject(forKey: ReaderModel.progressKey(for: book))
        UserDefaults.standard.removeObject(forKey: ReaderModel.pageCountKey(for: book))
        CoverCache.shared.remove(book)
        reload()
    }
}
