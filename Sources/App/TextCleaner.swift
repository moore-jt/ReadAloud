import Foundation
import MLX
import MLXLLM
import MLXLMCommon
import UIKit

/// Rewrites a messy article with a small language model on the phone and
/// replaces the original with the result. The model downloads from Hugging Face on first
/// use and is only in memory while a cleanup runs.
@MainActor
final class TextCleaner: ObservableObject {
    struct Job: Equatable {
        let articleID: UUID
        var status: String
        var progress: Double
    }

    @Published private(set) var job: Job?
    @Published var message: String?
    private var task: Task<Void, Never>?

    private static let instructions = """
        You repair text that was extracted from a PDF or web page so it can be read aloud. \
        Join words split by a hyphen at a line break and join wrapped lines. \
        Remove page numbers, repeated page headers and footers, citation markers such as [12], \
        stray symbols and menu or advertisement fragments. Fix obvious scanning errors. \
        Keep every sentence in its original wording and order. Never summarize, explain or add anything. \
        Reply with only the repaired text.
        """

    func clean(_ article: Article, in library: LibraryStore, speech: SpeechController) {
        guard job == nil else { return }
        let text = library.text(for: article)
        job = Job(articleID: article.id, status: "Getting the cleanup model (880 MB the first time)", progress: 0)
        UIApplication.shared.isIdleTimerDisabled = true

        task = Task {
            do {
                // The app defaults to the CPU; this model needs the GPU.
                let (cleaned, report) = try await Device.withDefaultDevice(.gpu) {
                    try await rewrite(text)
                }
                if cleaned == text {
                    // Leave the saved audio alone.
                    message = "Nothing needed changing. \(report)"
                } else {
                    // The player may still hold the old text and audio.
                    speech.forget(article.id)
                    message = library.replaceText(cleaned, for: article.id)
                        ? "Replaced the text with the cleaned version. \(report)"
                        : "The cleaned text could not be saved."
                }
            } catch {
                if !Task.isCancelled {
                    message = "Cleanup failed: \(error.localizedDescription)"
                }
            }
            job = nil
            UIApplication.shared.isIdleTimerDisabled = false
            // The model is gone by now; hand its working memory back too.
            Memory.clearCache()
        }
    }

    func cancel() {
        task?.cancel()
    }

    private func rewrite(_ text: String) async throws -> (String, report: String) {
        Memory.cacheLimit = 20 * 1024 * 1024
        // shortcut: the model sits in the system cache folder, which iOS may
        // empty when storage runs low; move it if re-downloads become a nuisance.
        let showProgress: @Sendable (Progress) -> Void = { [weak self] progress in
            let fraction = progress.fractionCompleted
            Task { @MainActor [weak self] in self?.job?.progress = fraction }
        }
        let model = try await loadModelContainer(
            from: HubDownloader(),
            using: HubTokenizerLoader(),
            configuration: LLMRegistry.qwen2_5_1_5b,
            progressHandler: showProgress
        )

        let blocks = CleanupText.blocks(from: text)
        var results: [String] = []
        var changed = 0, unchanged = 0, rejected = 0
        for (index, block) in blocks.enumerated() {
            job?.status = "Cleaning part \(index + 1) of \(blocks.count)"
            job?.progress = Double(index) / Double(blocks.count)
            let output = try await generate(block, with: model)
            let result = CleanupText.accept(output, for: block)
            // Saving tidies the text anyway, so rewrapped lines do not count as a change.
            if TidyText.tidy(output, isPDF: false) == TidyText.tidy(block, isPDF: false) {
                unchanged += 1
            } else if result == block {
                rejected += 1
            } else {
                changed += 1
            }
            results.append(result)
        }
        return (CleanupText.join(results), "Parts changed: \(changed), unchanged: \(unchanged), rejected: \(rejected).")
    }

    /// The model runs on the GPU, which iOS forbids in the background, so this
    /// waits while the app is away and redoes a part that was interrupted.
    private func generate(_ block: String, with model: ModelContainer) async throws -> String {
        while true {
            while UIApplication.shared.applicationState != .active {
                try await Task.sleep(for: .seconds(1))
            }

            let session = ChatSession(
                model,
                instructions: Self.instructions,
                generateParameters: GenerateParameters(maxTokens: 1024, temperature: 0)
            )
            var output = ""
            var interrupted = false
            for try await piece in session.streamResponse(to: block, role: .user) {
                if UIApplication.shared.applicationState != .active {
                    interrupted = true
                    break
                }
                output += piece
            }
            await session.synchronize()
            try Task.checkCancellation()
            if !interrupted { return output }
        }
    }
}
