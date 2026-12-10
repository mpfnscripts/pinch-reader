import Foundation
import Security
import UIKit

// MARK: - Models

struct KomgaLibrary: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
}

struct KomgaPage<T: Decodable>: Decodable {
    let content: [T]
    let last: Bool
}

struct KomgaSeries: Decodable, Identifiable, Hashable {
    let id: String
    let name: String
    let booksCount: Int
    let booksUnreadCount: Int
    let metadata: Metadata

    struct Metadata: Decodable, Hashable {
        let title: String
    }

    var title: String { metadata.title.isEmpty ? name : metadata.title }
}

struct KomgaBook: Decodable, Identifiable, Hashable {
    let id: String
    let seriesId: String
    let seriesTitle: String?
    let name: String
    let media: Media
    let metadata: Metadata
    let readProgress: ReadProgress?

    struct Media: Decodable, Hashable {
        let status: String
        let mediaType: String
        let pagesCount: Int
        let mediaProfile: String?
        let epubDivinaCompatible: Bool?
    }

    struct Metadata: Decodable, Hashable {
        let title: String
        let number: String
    }

    struct ReadProgress: Decodable, Hashable {
        let page: Int
        let completed: Bool
    }

    var title: String { metadata.title.isEmpty ? name : metadata.title }

    var displayTitle: String {
        guard let seriesTitle, !seriesTitle.isEmpty, !title.localizedCaseInsensitiveContains(seriesTitle) else { return title }
        return "\(seriesTitle) – \(title)"
    }

    var isCompleted: Bool { readProgress?.completed ?? false }

    /// Text-only EPUBs can't be streamed as page images.
    var isStreamable: Bool {
        guard media.status == "READY", media.pagesCount > 0 else { return false }
        if media.mediaProfile == "EPUB" || media.mediaType == "application/epub+zip" {
            return media.epubDivinaCompatible ?? false
        }
        return true
    }

    /// Only CBZ and PDF can be read once downloaded to the phone.
    var localFileExtension: String? {
        switch media.mediaType {
        case "application/zip", "application/x-zip-compressed", "application/vnd.comicbook+zip": return "cbz"
        case "application/pdf": return "pdf"
        default: return nil
        }
    }

    var localFileName: String {
        var base = name
        if let seriesTitle, !seriesTitle.isEmpty, !name.localizedCaseInsensitiveContains(seriesTitle) {
            base = "\(seriesTitle) - \(name)"
        }
        let cleaned = base.components(separatedBy: CharacterSet(charactersIn: "/\\:?*\"<>|")).joined(separator: "-")
        return "\(cleaned).\(localFileExtension ?? "cbz")"
    }
}

enum KomgaError: LocalizedError {
    case invalidURL
    case unauthorized
    case http(Int)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "That server address doesn't look right."
        case .unauthorized: return "Komga rejected the login. Check your username/password or API key."
        case .http(let code): return "The server returned an error (HTTP \(code))."
        case .badResponse: return "The server sent something unexpected. Is this a Komga server?"
        }
    }
}

// MARK: - Credentials

struct KomgaCredentials: Codable, Equatable {
    var server = ""
    var username = ""
    var password = ""
    var apiKey = ""
    var useAPIKey = false
}

enum Keychain {
    private static let service = "PinchReader.Komga"

    static func save(_ data: Data, account: String) {
        delete(account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            kSecValueData as String: data
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func load(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// MARK: - Client

final class KomgaClient {
    private enum Auth {
        case basic(String)
        case apiKey(String)
    }

    let baseURL: URL
    private let auth: Auth
    private let session: URLSession
    private let imageCache = NSCache<NSString, UIImage>()

    init(credentials: KomgaCredentials) throws {
        guard let url = Self.normalize(credentials.server) else { throw KomgaError.invalidURL }
        baseURL = url
        if credentials.useAPIKey {
            auth = .apiKey(credentials.apiKey.trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            let pair = "\(credentials.username):\(credentials.password)"
            auth = .basic(Data(pair.utf8).base64EncodedString())
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 30
        config.httpMaximumConnectionsPerHost = 4
        session = URLSession(configuration: config)
        imageCache.countLimit = 300
    }

    static func normalize(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            text = "http://" + text
        }
        while text.hasSuffix("/") { text.removeLast() }
        for suffix in ["/api/v1", "/api"] where text.lowercased().hasSuffix(suffix) {
            text.removeLast(suffix.count)
        }
        guard let url = URL(string: text), url.host != nil else { return nil }
        return url
    }

    // MARK: Requests

    func makeRequest(
        _ path: String,
        query: [URLQueryItem] = [],
        method: String = "GET",
        json: Any? = nil,
        accept: String = "application/json"
    ) -> URLRequest {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.httpMethod = method
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let json, let body = try? JSONSerialization.data(withJSONObject: json) {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        switch auth {
        case .basic(let token): request.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        case .apiKey(let key): request.setValue(key, forHTTPHeaderField: "X-API-Key")
        }
        return request
    }

    @discardableResult
    func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw KomgaError.badResponse }
        switch http.statusCode {
        case 200..<300: return data
        case 401, 403: throw KomgaError.unauthorized
        default: throw KomgaError.http(http.statusCode)
        }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw KomgaError.badResponse
        }
    }

    /// Blocking fetch for use on the reader's background render queue.
    func syncData(_ request: URLRequest) -> Data? {
        let semaphore = DispatchSemaphore(value: 0)
        var result: Data?
        session.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                result = data
            }
            semaphore.signal()
        }.resume()
        _ = semaphore.wait(timeout: .now() + 60)
        return result
    }

    // MARK: Endpoints

    func libraries() async throws -> [KomgaLibrary] {
        let data = try await send(makeRequest("api/v1/libraries"))
        return try decode([KomgaLibrary].self, data)
    }

    func series(libraryId: String?, search: String, page: Int, size: Int = 40) async throws -> KomgaPage<KomgaSeries> {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var query = [URLQueryItem(name: "page", value: "\(page)"), URLQueryItem(name: "size", value: "\(size)")]
        if term.isEmpty { query.append(URLQueryItem(name: "sort", value: "metadata.titleSort,asc")) }

        var body: [String: Any] = [:]
        if let libraryId { body["condition"] = ["libraryId": ["operator": "is", "value": libraryId]] }
        if !term.isEmpty { body["fullTextSearch"] = term }

        do {
            let data = try await send(makeRequest("api/v1/series/list", query: query, method: "POST", json: body))
            return try decode(KomgaPage<KomgaSeries>.self, data)
        } catch KomgaError.http(let code) where [400, 404, 405].contains(code) {
            // Komga older than 1.19 only has the GET endpoint.
            var legacy = query
            if let libraryId { legacy.append(URLQueryItem(name: "library_id", value: libraryId)) }
            if !term.isEmpty { legacy.append(URLQueryItem(name: "search", value: term)) }
            let data = try await send(makeRequest("api/v1/series", query: legacy))
            return try decode(KomgaPage<KomgaSeries>.self, data)
        }
    }

    func books(seriesId: String) async throws -> [KomgaBook] {
        let query = [
            URLQueryItem(name: "unpaged", value: "true"),
            URLQueryItem(name: "sort", value: "metadata.numberSort,asc")
        ]
        let data = try await send(makeRequest("api/v1/series/\(seriesId)/books", query: query))
        return try decode(KomgaPage<KomgaBook>.self, data).content
    }

    func inProgressBooks() async throws -> [KomgaBook] {
        let query = [
            URLQueryItem(name: "page", value: "0"),
            URLQueryItem(name: "size", value: "20"),
            URLQueryItem(name: "sort", value: "readProgress.readDate,desc")
        ]
        let body: [String: Any] = ["condition": ["readStatus": ["operator": "is", "value": "IN_PROGRESS"]]]
        do {
            let data = try await send(makeRequest("api/v1/books/list", query: query, method: "POST", json: body))
            return try decode(KomgaPage<KomgaBook>.self, data).content
        } catch KomgaError.http(let code) where [400, 404, 405].contains(code) {
            let legacy = query + [URLQueryItem(name: "read_status", value: "IN_PROGRESS")]
            let data = try await send(makeRequest("api/v1/books", query: legacy))
            return try decode(KomgaPage<KomgaBook>.self, data).content
        }
    }

    /// `page` is 1-based, like Komga.
    func updateProgress(bookId: String, page: Int, completed: Bool) async {
        let request = makeRequest(
            "api/v1/books/\(bookId)/read-progress",
            method: "PATCH",
            json: ["page": page, "completed": completed] as [String: Any]
        )
        _ = try? await send(request)
    }

    func markRead(bookId: String) async throws {
        try await send(makeRequest("api/v1/books/\(bookId)/read-progress", method: "PATCH", json: ["completed": true] as [String: Any]))
    }

    func markUnread(bookId: String) async throws {
        try await send(makeRequest("api/v1/books/\(bookId)/read-progress", method: "DELETE"))
    }

    func downloadFile(bookId: String) async throws -> URL {
        let request = makeRequest("api/v1/books/\(bookId)/file", accept: "*/*")
        let (url, response) = try await session.download(for: request)
        guard let http = response as? HTTPURLResponse else { throw KomgaError.badResponse }
        guard (200..<300).contains(http.statusCode) else {
            try? FileManager.default.removeItem(at: url)
            throw http.statusCode == 401 || http.statusCode == 403 ? KomgaError.unauthorized : KomgaError.http(http.statusCode)
        }
        return url
    }

    /// Cover thumbnails, cached in memory.
    func thumbnail(_ path: String) async -> UIImage? {
        let key = path as NSString
        if let cached = imageCache.object(forKey: key) { return cached }
        guard
            let data = try? await send(makeRequest(path, accept: "image/*")),
            let image = UIImage(data: data)
        else { return nil }
        imageCache.setObject(image, forKey: key)
        return image
    }
}

// MARK: - Streaming pages

final class KomgaPageSource: PageSource {
    private let client: KomgaClient
    private let bookId: String
    let pageCount: Int

    init(client: KomgaClient, bookId: String, pageCount: Int) {
        self.client = client
        self.bookId = bookId
        self.pageCount = pageCount
    }

    func image(at index: Int, targetPoints: CGFloat) -> UIImage? {
        let path = "api/v1/books/\(bookId)/pages/\(index + 1)"
        if let data = client.syncData(client.makeRequest(path, accept: "image/*")),
           let image = ImageDownsampler.downsample(data: data, maxPixel: targetPoints * 3) {
            return image
        }
        // Formats iOS can't decode (e.g. JPEG XL): ask Komga to convert.
        let converted = client.makeRequest(path, query: [URLQueryItem(name: "convert", value: "jpeg")], accept: "image/*")
        guard let data = client.syncData(converted) else { return nil }
        return ImageDownsampler.downsample(data: data, maxPixel: targetPoints * 3)
    }
}

/// Debounces page changes and PATCHes read progress back to Komga. Main thread only.
final class KomgaProgressSync {
    private let client: KomgaClient
    private let bookId: String
    private var latest: (index: Int, count: Int)?
    private var lastSent: Int?
    private var pending: DispatchWorkItem?

    init(client: KomgaClient, bookId: String) {
        self.client = client
        self.bookId = bookId
    }

    func update(index: Int, count: Int) {
        latest = (index, count)
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flush() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    func flush() {
        pending?.cancel()
        pending = nil
        guard let latest, latest.index != lastSent else { return }
        lastSent = latest.index
        let client = client
        let bookId = bookId
        let completed = latest.index >= latest.count - 1
        Task { await client.updateProgress(bookId: bookId, page: latest.index + 1, completed: completed) }
    }
}

extension ReaderItem {
    static func komga(_ book: KomgaBook, siblings: [KomgaBook], client: KomgaClient) -> ReaderItem {
        let sync = KomgaProgressSync(client: client, bookId: book.id)
        let start = book.isCompleted ? 0 : max((book.readProgress?.page ?? 1) - 1, 0)
        let position = siblings.firstIndex { $0.id == book.id }
        return ReaderItem(
            id: "komga:\(book.id)",
            title: book.displayTitle,
            startPage: start,
            makeSource: {
                guard book.isStreamable else { return nil }
                return KomgaPageSource(client: client, bookId: book.id, pageCount: book.media.pagesCount)
            },
            failureMessage: book.isStreamable
                ? "Couldn't load this book from Komga."
                : "This book can't be shown page by page (it may be a text EPUB or still being analyzed).",
            onPageChange: { index, count in sync.update(index: index, count: count) },
            onClose: { sync.flush() },
            nextItem: {
                guard let position, position + 1 < siblings.count else { return nil }
                return .komga(siblings[position + 1], siblings: siblings, client: client)
            }
        )
    }
}

// MARK: - Store

final class KomgaStore: ObservableObject {
    @Published private(set) var client: KomgaClient?
    @Published private(set) var credentials = KomgaCredentials()

    private static let account = "credentials"

    init() {
        if let data = Keychain.load(account: Self.account),
           let saved = try? JSONDecoder().decode(KomgaCredentials.self, from: data) {
            credentials = saved
            client = try? KomgaClient(credentials: saved)
        }
    }

    /// Tests the login against the server, then saves it.
    func connect(_ newCredentials: KomgaCredentials) async throws {
        let newClient = try KomgaClient(credentials: newCredentials)
        _ = try await newClient.libraries()
        if let data = try? JSONEncoder().encode(newCredentials) {
            Keychain.save(data, account: Self.account)
        }
        await MainActor.run {
            self.credentials = newCredentials
            self.client = newClient
        }
    }

    func signOut() {
        Keychain.delete(account: Self.account)
        var kept = credentials
        kept.password = ""
        kept.apiKey = ""
        credentials = kept
        client = nil
    }
}
