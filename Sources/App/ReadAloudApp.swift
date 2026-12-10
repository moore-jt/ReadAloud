import MLX
import SwiftUI

@main
struct ReadAloudApp: App {
    @StateObject private var library = LibraryStore()
    @StateObject private var speech = SpeechController()
    @StateObject private var cleaner = TextCleaner()

    init() {
        // iOS kills the app if it uses the GPU off screen, and the voice builds
        // its pronunciation network in a detached task that a scoped setting
        // never reaches. Must run before any other MLX call.
        Device.setDefault(device: .cpu)
    }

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
