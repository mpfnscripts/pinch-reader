import SwiftUI

// MARK: - Root

struct KomgaRootView: View {
    @EnvironmentObject private var komga: KomgaStore

    var body: some View {
        if let client = komga.client {
            KomgaHomeView(client: client)
                .id(ObjectIdentifier(client))
        } else {
            NavigationStack { KomgaLoginView() }
        }
    }
}

// MARK: - Login

struct KomgaLoginView: View {
    @EnvironmentObject private var komga: KomgaStore
    @State private var form = KomgaCredentials()
    @State private var connecting = false
    @State private var error: String?

    private var canConnect: Bool {
        !form.server.trimmingCharacters(in: .whitespaces).isEmpty &&
            (form.useAPIKey ? !form.apiKey.isEmpty : (!form.username.isEmpty && !form.password.isEmpty))
    }

    var body: some View {
        Form {
            Section {
                TextField("http://192.168.1.20:25600", text: $form.server)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Server address")
            } footer: {
                Text("The address you use to open Komga in a browser, including the port (default 25600) and any base path.")
            }

            Section("Sign in") {
                Picker("Method", selection: $form.useAPIKey) {
                    Text("Password").tag(false)
                    Text("API key").tag(true)
                }
                .pickerStyle(.segmented)

                if form.useAPIKey {
                    SecureField("API key", text: $form.apiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    TextField("Email / username", text: $form.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $form.password)
                }
            }

            if let error {
                Section {
                    Text(error).foregroundColor(.red)
                }
            }

            Section {
                Button {
                    connect()
                } label: {
                    HStack {
                        Spacer()
                        if connecting { ProgressView() } else { Text("Connect").bold() }
                        Spacer()
                    }
                }
                .disabled(!canConnect || connecting)
            } footer: {
                Text("Your login is stored in the iPhone Keychain. API keys can be created in Komga under Account settings › API keys.")
            }
        }
        .navigationTitle("Connect to Komga")
        .onAppear { form = komga.credentials }
    }

    private func connect() {
        connecting = true
        error = nil
        let attempt = form
        Task {
            do {
                try await komga.connect(attempt)
            } catch {
                self.error = error.localizedDescription
            }
            connecting = false
        }
    }
}

// MARK: - Home (libraries + continue reading)

struct KomgaHomeView: View {
    let client: KomgaClient
    @EnvironmentObject private var komga: KomgaStore

    @State private var libraries: [KomgaLibrary] = []
    @State private var continueReading: [KomgaBook] = []
    @State private var loading = false
    @State private var error: String?
    @State private var readerItem: ReaderItem?

    var body: some View {
        NavigationStack {
            List {
                if !continueReading.isEmpty {
                    Section("Continue reading") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 14) {
                                ForEach(continueReading) { book in
                                    Button { open(book) } label: {
                                        KomgaContinueCell(client: client, book: book)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 6)
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                    }
                }

                Section("Libraries") {
                    NavigationLink {
                        KomgaSeriesGridView(client: client, library: nil)
                    } label: {
                        Label("All libraries", systemImage: "square.stack.3d.up")
                    }
                    ForEach(libraries) { library in
                        NavigationLink {
                            KomgaSeriesGridView(client: client, library: library)
                        } label: {
                            Label(library.name, systemImage: "books.vertical")
                        }
                    }
                }

                if let error {
                    Section {
                        Text(error).foregroundColor(.red)
                        Button("Try again") { Task { await load() } }
                    }
                }
            }
            .navigationTitle("Komga")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Text(client.baseURL.absoluteString)
                        Button("Sign out", role: .destructive) { komga.signOut() }
                    } label: {
                        Image(systemName: "person.crop.circle")
                    }
                }
            }
            .overlay {
                if loading && libraries.isEmpty { ProgressView() }
            }
            .refreshable { await load() }
            .task { await load() }
        }
        .fullScreenCover(item: $readerItem, onDismiss: { Task { await load() } }) { item in
            ReaderView(item: item)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            libraries = try await client.libraries()
            continueReading = (try? await client.inProgressBooks()) ?? []
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func open(_ book: KomgaBook) {
        Task {
            let siblings = (try? await client.books(seriesId: book.seriesId)) ?? [book]
            let fresh = siblings.first { $0.id == book.id } ?? book
            readerItem = .komga(fresh, siblings: siblings, client: client)
        }
    }
}

// MARK: - Series grid

struct KomgaSeriesGridView: View {
    let client: KomgaClient
    let library: KomgaLibrary?

    @State private var series: [KomgaSeries] = []
    @State private var page = 0
    @State private var reachedEnd = false
    @State private var loading = false
    @State private var search = ""
    @State private var error: String?

    private let columns = [GridItem(.adaptive(minimum: 105, maximum: 170), spacing: 16)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 20) {
                ForEach(series) { item in
                    NavigationLink {
                        KomgaSeriesView(client: client, series: item)
                    } label: {
                        KomgaSeriesCell(client: client, series: item)
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        if item.id == series.last?.id { Task { await loadMore() } }
                    }
                }
            }
            .padding()

            if loading {
                ProgressView().padding()
            } else if let error {
                VStack(spacing: 8) {
                    Text(error).foregroundColor(.red).multilineTextAlignment(.center)
                    Button("Try again") { Task { await reload() } }
                }
                .padding()
            } else if series.isEmpty && reachedEnd {
                Text(search.isEmpty ? "No series here yet." : "No series match “\(search)”.")
                    .foregroundColor(.secondary)
                    .padding(.top, 40)
            }
        }
        .navigationTitle(library?.name ?? "All libraries")
        .searchable(text: $search, prompt: "Search series")
        .onSubmit(of: .search) { Task { await reload() } }
        .onChange(of: search) { text in
            if text.isEmpty { Task { await reload() } }
        }
        .refreshable { await reload() }
        .task {
            if series.isEmpty { await reload() }
        }
    }

    private func reload() async {
        page = 0
        reachedEnd = false
        series = []
        await loadMore()
    }

    private func loadMore() async {
        guard !loading, !reachedEnd else { return }
        loading = true
        defer { loading = false }
        do {
            let result = try await client.series(libraryId: library?.id, search: search, page: page)
            let known = Set(series.map(\.id))
            series += result.content.filter { !known.contains($0.id) }
            reachedEnd = result.last
            page += 1
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Series detail (book list)

struct KomgaSeriesView: View {
    let client: KomgaClient
    let series: KomgaSeries

    @EnvironmentObject private var library: Library
    @State private var books: [KomgaBook] = []
    @State private var loading = false
    @State private var error: String?
    @State private var readerItem: ReaderItem?
    @State private var downloading: Set<String> = []
    @State private var actionError: String?

    private var nextUp: KomgaBook? {
        books.first { $0.readProgress != nil && !$0.isCompleted }
            ?? books.first { !$0.isCompleted }
    }

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 14) {
                    KomgaThumbnail(client: client, path: "api/v1/series/\(series.id)/thumbnail")
                        .frame(width: 92, height: 130)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 8) {
                        Text(series.title).font(.headline)
                        Text("\(series.booksCount) books · \(series.booksUnreadCount) unread")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                        if let next = nextUp {
                            Button { open(next) } label: {
                                Label(next.readProgress == nil ? "Start reading" : "Continue", systemImage: "play.fill")
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Books") {
                if loading && books.isEmpty {
                    ProgressView()
                }
                if let error {
                    Text(error).foregroundColor(.red)
                }
                ForEach(books) { book in
                    Button { open(book) } label: {
                        KomgaBookRow(
                            client: client,
                            book: book,
                            downloaded: isDownloaded(book),
                            downloading: downloading.contains(book.id)
                        )
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        if book.localFileExtension != nil && !isDownloaded(book) {
                            Button { download(book) } label: {
                                Label("Download", systemImage: "arrow.down.circle")
                            }
                            .tint(.blue)
                        }
                    }
                    .swipeActions(edge: .leading) {
                        Button { toggleRead(book) } label: {
                            Label(book.isCompleted ? "Unread" : "Read",
                                  systemImage: book.isCompleted ? "circle" : "checkmark.circle")
                        }
                        .tint(.green)
                    }
                    .contextMenu {
                        Button { toggleRead(book) } label: {
                            Label(book.isCompleted ? "Mark as unread" : "Mark as read",
                                  systemImage: book.isCompleted ? "circle" : "checkmark.circle")
                        }
                        if book.localFileExtension != nil && !isDownloaded(book) {
                            Button { download(book) } label: {
                                Label("Download to device", systemImage: "arrow.down.circle")
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(series.title)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .fullScreenCover(item: $readerItem, onDismiss: { Task { await load() } }) { item in
            ReaderView(item: item)
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(actionError ?? "")
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            books = try await client.books(seriesId: series.id)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func open(_ book: KomgaBook) {
        readerItem = .komga(book, siblings: books, client: client)
    }

    private func isDownloaded(_ book: KomgaBook) -> Bool {
        library.books.contains { $0.url.lastPathComponent == book.localFileName }
    }

    private func toggleRead(_ book: KomgaBook) {
        Task {
            do {
                if book.isCompleted {
                    try await client.markUnread(bookId: book.id)
                } else {
                    try await client.markRead(bookId: book.id)
                }
                await load()
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    private func download(_ book: KomgaBook) {
        downloading.insert(book.id)
        Task {
            defer { downloading.remove(book.id) }
            do {
                let temp = try await client.downloadFile(bookId: book.id)
                let named = FileManager.default.temporaryDirectory.appendingPathComponent(book.localFileName)
                try? FileManager.default.removeItem(at: named)
                try FileManager.default.moveItem(at: temp, to: named)
                library.importFiles([named])
                try? FileManager.default.removeItem(at: named)
            } catch {
                actionError = "Download failed: \(error.localizedDescription)"
            }
        }
    }
}

// MARK: - Cells

struct KomgaThumbnail: View {
    let client: KomgaClient
    let path: String
    @State private var image: UIImage?

    var body: some View {
        Color(white: 0.14)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "book.closed")
                        .foregroundColor(.secondary)
                }
            }
            .clipped()
            .task(id: path) {
                image = await client.thumbnail(path)
            }
    }
}

struct KomgaSeriesCell: View {
    let client: KomgaClient
    let series: KomgaSeries

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(0.7, contentMode: .fit)
                .overlay {
                    KomgaThumbnail(client: client, path: "api/v1/series/\(series.id)/thumbnail")
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topTrailing) {
                    if series.booksUnreadCount > 0 {
                        Text("\(series.booksUnreadCount)")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(Color.accentColor, in: Capsule())
                            .foregroundColor(.white)
                            .padding(5)
                    }
                }
                .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
            Text(series.title)
                .font(.caption.weight(.medium))
                .lineLimit(2)
                .foregroundColor(.primary)
            Text("\(series.booksCount) book\(series.booksCount == 1 ? "" : "s")")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }
}

struct KomgaContinueCell: View {
    let client: KomgaClient
    let book: KomgaBook

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            KomgaThumbnail(client: client, path: "api/v1/books/\(book.id)/thumbnail")
                .frame(width: 96, height: 136)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .bottom) {
                    if let progress = book.readProgress, book.media.pagesCount > 0 {
                        GeometryReader { geo in
                            Rectangle()
                                .fill(Color.accentColor)
                                .frame(width: geo.size.width * CGFloat(progress.page) / CGFloat(book.media.pagesCount))
                        }
                        .frame(height: 4)
                    }
                }
            Text(book.seriesTitle ?? book.title)
                .font(.caption.weight(.medium))
                .lineLimit(1)
            Text(book.title)
                .font(.caption2)
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .frame(width: 96)
    }
}

struct KomgaBookRow: View {
    let client: KomgaClient
    let book: KomgaBook
    let downloaded: Bool
    let downloading: Bool

    private var progressText: String {
        if book.isCompleted { return "Read" }
        if let progress = book.readProgress {
            return "Page \(progress.page) of \(book.media.pagesCount)"
        }
        return "\(book.media.pagesCount) pages"
    }

    var body: some View {
        HStack(spacing: 12) {
            KomgaThumbnail(client: client, path: "api/v1/books/\(book.id)/thumbnail")
                .frame(width: 46, height: 66)
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .opacity(book.isCompleted ? 0.5 : 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(book.title)
                    .font(.subheadline.weight(book.isCompleted ? .regular : .semibold))
                    .foregroundColor(book.isCompleted ? .secondary : .primary)
                    .lineLimit(2)
                Text(progressText)
                    .font(.caption)
                    .foregroundColor(book.readProgress != nil && !book.isCompleted ? .accentColor : .secondary)
            }
            Spacer()
            if downloading {
                ProgressView()
            } else if downloaded {
                Image(systemName: "arrow.down.circle.fill")
                    .foregroundColor(.secondary)
            }
            if book.isCompleted {
                Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
            }
        }
        .contentShape(Rectangle())
    }
}
