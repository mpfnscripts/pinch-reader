import UIKit
import PDFKit
import ImageIO
import ZIPFoundation

/// Something that can hand out page images by index. Not thread-safe:
/// always call from a single serial queue.
protocol PageSource: AnyObject {
    var pageCount: Int { get }
    /// Renders page `index` so its longest side is roughly `targetPoints` points.
    func image(at index: Int, targetPoints: CGFloat) -> UIImage?
}

enum PageSourceFactory {
    static func make(for book: Book) -> PageSource? {
        book.isPDF ? PDFPageSource(url: book.url) : CBZPageSource(url: book.url)
    }
}

// MARK: - PDF

final class PDFPageSource: PageSource {
    private let document: PDFDocument

    init?(url: URL) {
        guard let document = PDFDocument(url: url), document.pageCount > 0 else { return nil }
        self.document = document
    }

    var pageCount: Int { document.pageCount }

    func image(at index: Int, targetPoints: CGFloat) -> UIImage? {
        guard let page = document.page(at: index) else { return nil }
        let box = page.bounds(for: .mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let rotated = abs(page.rotation) % 180 == 90
        let width = rotated ? box.height : box.width
        let height = rotated ? box.width : box.height
        let scale = targetPoints / max(width, height)
        let size = CGSize(width: (width * scale).rounded(), height: (height * scale).rounded())
        return page.thumbnail(of: size, for: .mediaBox)
    }
}

// MARK: - CBZ (zip of images)

final class CBZPageSource: PageSource {
    private static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "webp", "bmp", "heic", "heif", "tif", "tiff"
    ]

    private let archive: Archive
    private let entries: [Entry]

    init?(url: URL) {
        guard let archive = try? Archive(url: url, accessMode: .read, pathEncoding: nil) else { return nil }
        var images: [Entry] = []
        for entry in archive where entry.type == .file {
            let path = entry.path
            if path.hasPrefix("__MACOSX") { continue }
            let fileName = (path as NSString).lastPathComponent
            if fileName.hasPrefix(".") { continue }
            let ext = (fileName as NSString).pathExtension.lowercased()
            if CBZPageSource.imageExtensions.contains(ext) {
                images.append(entry)
            }
        }
        guard !images.isEmpty else { return nil }
        self.archive = archive
        self.entries = images.sorted {
            $0.path.localizedStandardCompare($1.path) == .orderedAscending
        }
    }

    var pageCount: Int { entries.count }

    func image(at index: Int, targetPoints: CGFloat) -> UIImage? {
        guard entries.indices.contains(index) else { return nil }
        var data = Data()
        do {
            _ = try archive.extract(entries[index], skipCRC32: true) { chunk in
                data.append(chunk)
            }
        } catch {
            return nil
        }
        // ~3x for retina screens.
        return ImageDownsampler.downsample(data: data, maxPixel: targetPoints * 3)
    }
}

enum ImageDownsampler {
    static func downsample(data: Data, maxPixel: CGFloat) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else {
            return UIImage(data: data)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cgImage)
    }
}

// MARK: - Covers

final class CoverCache {
    static let shared = CoverCache()

    private let cache = NSCache<NSString, UIImage>()
    private let queue = DispatchQueue(label: "covers", qos: .utility)

    func cover(for book: Book) async -> UIImage? {
        let key = book.id as NSString
        if let cached = cache.object(forKey: key) { return cached }
        return await withCheckedContinuation { continuation in
            queue.async {
                let image = PageSourceFactory.make(for: book)?.image(at: 0, targetPoints: 260)
                if let image { self.cache.setObject(image, forKey: key) }
                continuation.resume(returning: image)
            }
        }
    }

    func remove(_ book: Book) {
        cache.removeObject(forKey: book.id as NSString)
    }
}
