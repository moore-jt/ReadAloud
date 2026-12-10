import SwiftUI

@main
struct ReadAloudApp: App {
    @StateObject private var library = LibraryStore()
    @StateObject private var speech = SpeechController()
    @StateObject private var cleaner = TextCleaner()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(library)
                .environmentObject(speech)
                .environmentObject(cleaner)
                .onOpenURL { url in
                    speech.handle(url: url)
                }
        }
    }
}
