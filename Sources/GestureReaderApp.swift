import SwiftUI

@main
struct GestureReaderApp: App {
    @StateObject private var library = Library()

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(library)
                .onOpenURL { url in
                    library.importFiles([url])
                }
                .preferredColorScheme(.dark)
        }
    }
}
