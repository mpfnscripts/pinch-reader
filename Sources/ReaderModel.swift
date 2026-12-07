import SwiftUI

enum FlipDirection {
    case forward, backward, none
}

final class ReaderModel: ObservableObject {
    @Published private(set) var index: Int = 0
    @Published private(set) var image: UIImage?
    @Published private(set) var direction: FlipDirection = .none
    @Published private(set) var failed = false

    let book: Book
    private(set) var pageCount: Int = 0

    private let source: PageSource?
    private let renderQueue = DispatchQueue(label: "reader.render", qos: .userInitiated)
    private var cache: [Int: UIImage] = [:]
    private var pending: Set<Int> = []
    private let targetPoints: CGFloat = 1400

    static func progressKey(for book: Book) -> String { "progress.\(book.id)" }
    static func pageCountKey(for book: Book) -> String { "pages.\(book.id)" }

    init(book: Book) {
        self.book = book
        self.source = PageSourceFactory.make(for: book)
        if let source {
            pageCount = source.pageCount
            let saved = UserDefaults.standard.integer(forKey: Self.progressKey(for: book))
            index = min(max(saved, 0), max(pageCount - 1, 0))
            UserDefaults.standard.set(pageCount, forKey: Self.pageCountKey(for: book))
            load(index)
        } else {
            failed = true
        }
    }

    func next() { go(to: index + 1, direction: .forward) }
    func previous() { go(to: index - 1, direction: .backward) }

    func go(to newIndex: Int, direction: FlipDirection = .none) {
        guard newIndex >= 0, newIndex < pageCount, newIndex != index else { return }
        self.direction = direction
        index = newIndex
        UserDefaults.standard.set(newIndex, forKey: Self.progressKey(for: book))
        load(newIndex)
    }

    private func load(_ i: Int) {
        if let cached = cache[i] {
            image = cached
        }
        request(i)
        request(i + 1)
        request(i - 1)
        request(i + 2)
        trimCache(around: i)
    }

    private func request(_ i: Int) {
        guard let source, i >= 0, i < pageCount, cache[i] == nil, !pending.contains(i) else { return }
        pending.insert(i)
        let size = targetPoints
        renderQueue.async { [weak self] in
            let rendered = source.image(at: i, targetPoints: size)
            DispatchQueue.main.async {
                guard let self else { return }
                self.pending.remove(i)
                if let rendered { self.cache[i] = rendered }
                if i == self.index { self.image = rendered }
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
