import SwiftUI

@main
struct GestureReaderApp: App {
    @StateObject private var library = Library()
    @StateObject private var komga = KomgaStore()

    var body: some Scene {
        WindowGroup {
            TabView {
                LibraryView()
                    .tabItem { Label("On Device", systemImage: "books.vertical") }
                KomgaRootView()
                    .tabItem { Label("Komga", systemImage: "server.rack") }
            }
            .environmentObject(library)
            .environmentObject(komga)
            .onOpenURL { url in
                library.importFiles([url])
            }
            .preferredColorScheme(.dark)
        }
    }
}
