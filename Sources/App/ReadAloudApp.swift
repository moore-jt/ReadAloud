import SwiftUI

@main
struct ReadAloudApp: App {
    @StateObject private var library = LibraryStore()
    @StateObject private var speech = SpeechController()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(library)
                .environmentObject(speech)
                .onOpenURL { url in
                    speech.handle(url: url)
                }
        }
    }
}
