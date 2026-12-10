import SwiftUI

enum FlipDirection {
    case forward, backward, none
}

/// Anything the reader can open: a local file or a book streamed from Komga.
struct ReaderItem: Identifiable {
    let id: String
    let title: String
    let startPage: Int
    let makeSource: () -> PageSource?
    var failureMessage = "Couldn't open this file."
    /// Called (on main) whenever the user moves to a new page: (index, pageCount).
    var onPageChange: (Int, Int) -> Void = { _, _ in }
    var onClose: () -> Void = {}
    /// The next chapter/volume, if any. Flipping past the last page opens it.
    var nextItem: (() -> ReaderItem?)? = nil
}

extension ReaderItem {
    static func local(_ book: Book) -> ReaderItem {
        ReaderItem(
            id: "local:\(book.id)",
            title: book.title,
            startPage: UserDefaults.standard.integer(forKey: ReaderModel.progressKey(for: book)),
            makeSource: {
                let source = PageSourceFactory.make(for: book)
                if let source {
                    UserDefaults.standard.set(source.pageCount, forKey: ReaderModel.pageCountKey(for: book))
                }
                return source
            },
            onPageChange: { index, _ in
                UserDefaults.standard.set(index, forKey: ReaderModel.progressKey(for: book))
            }
        )
    }
}

final class ReaderModel: ObservableObject {
    @Published private(set) var item: ReaderItem
    @Published private(set) var index: Int = 0
    @Published private(set) var image: UIImage?
    @Published private(set) var direction: FlipDirection = .none
    @Published private(set) var failed = false
    /// True after trying to flip past the last page; shows the end-of-book card.
    @Published private(set) var atEnd = false
    @Published private(set) var upNextTitle: String?
    @Published private(set) var pageLoadFailed = false

    private(set) var pageCount: Int = 0

    private var source: PageSource?
    private var upNext: ReaderItem?
    private var generation = 0
    private let renderQueue = DispatchQueue(label: "reader.render", qos: .userInitiated)
    private var cache: [Int: UIImage] = [:]
    private var pending: Set<Int> = []
    private let targetPoints: CGFloat = 1400

    static func progressKey(for book: Book) -> String { "progress.\(book.id)" }
    static func pageCountKey(for book: Book) -> String { "pages.\(book.id)" }

    init(item: ReaderItem) {
        self.item = item
        open(item)
    }

    private func open(_ newItem: ReaderItem) {
        generation += 1
        cache.removeAll()
        pending.removeAll()
        item = newItem
        atEnd = false
        upNext = nil
        upNextTitle = nil
        source = newItem.makeSource()
        if let source, source.pageCount > 0 {
            failed = false
            pageCount = source.pageCount
            index = min(max(newItem.startPage, 0), pageCount - 1)
            load(index)
        } else {
            failed = true
            pageCount = 0
            image = nil
        }
    }

    func next() {
        guard pageCount > 0 else { return }
        if index < pageCount - 1 {
            go(to: index + 1, direction: .forward)
        } else if atEnd {
            guard let upcoming = upNext else { return }
            item.onClose()
            direction = .forward
            open(upcoming)
        } else {
            upNext = item.nextItem?()
            upNextTitle = upNext?.title
            atEnd = true
        }
    }

    func previous() {
        if atEnd {
            atEnd = false
            return
        }
        go(to: index - 1, direction: .backward)
    }

    func go(to newIndex: Int, direction: FlipDirection = .none) {
        atEnd = false
        guard newIndex >= 0, newIndex < pageCount, newIndex != index else { return }
        self.direction = direction
        index = newIndex
        item.onPageChange(newIndex, pageCount)
        load(newIndex)
    }

    func close() {
        item.onClose()
    }

    func retry() {
        pageLoadFailed = false
        load(index)
    }

    private func load(_ i: Int) {
        pageLoadFailed = false
        if let cached = cache[i] {
            image = cached
        }
        request(i)
        request(i + 1)
        request(i + 2)
        request(i - 1)
        trimCache(around: i)
    }

    private func request(_ i: Int) {
        guard let source, i >= 0, i < pageCount, cache[i] == nil, !pending.contains(i) else { return }
        pending.insert(i)
        let size = targetPoints
        let gen = generation
        renderQueue.async { [weak self] in
            let rendered = source.image(at: i, targetPoints: size)
            DispatchQueue.main.async {
                guard let self, gen == self.generation else { return }
                self.pending.remove(i)
                if let rendered { self.cache[i] = rendered }
                if i == self.index {
                    if let rendered { self.image = rendered } else { self.pageLoadFailed = true }
                }
                self.trimCache(around: self.index)
            }
        }
    }

    private func trimCache(around center: Int) {
        for key in cache.keys where abs(key - center) > 3 {
            cache.removeValue(forKey: key)
        }
    }
}
