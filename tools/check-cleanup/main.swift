// Run by CI: swiftc Sources/App/CleanupText.swift Sources/Core/ReadingText.swift tools/check-cleanup/main.swift

func check(_ condition: Bool, _ name: String) {
    precondition(condition, name)
}

let sentence = "This is one sentence of an article that needs cleaning."
let long = Array(repeating: sentence, count: 100).joined(separator: "\n")
let blocks = CleanupText.blocks(from: long, limit: 500)
check(blocks.count > 1, "long text is split")
check(blocks.allSatisfy { $0.count <= 500 }, "blocks stay under the limit")
check(blocks.joined(separator: "\n") == long, "no text is lost")

let oneLine = Array(repeating: "word", count: 500).joined(separator: " ")
check(CleanupText.blocks(from: oneLine, limit: 100).joined(separator: " ") == oneLine, "a huge line is cut between words")
check(CleanupText.blocks(from: " \n\n ").isEmpty, "blank text has no blocks")

check(CleanupText.accept(" \(sentence) ", for: sentence) == sentence, "a faithful rewrite is used")
check(CleanupText.accept("A summary.", for: sentence) == sentence, "a summary is rejected")
check(CleanupText.accept(sentence + sentence, for: sentence) == sentence, "invented text is rejected")
check(CleanupText.accept("", for: sentence) == sentence, "empty output is rejected")

check(CleanupText.join(["It ended.", "Next"]) == "It ended.\n\nNext", "sentence end starts a paragraph")
check(CleanupText.join(["It went", "on."]) == "It went on.", "a cut sentence is rejoined")

let done: Set = [2, 3]
check(ReadingText.nextToRender(from: 2, count: 5, isDone: done.contains) == 4, "rendering starts at the listener")
check(ReadingText.nextToRender(from: 4, count: 5, isDone: [4].contains) == 0, "then wraps to the skipped start")
check(ReadingText.nextToRender(from: 9, count: 5, isDone: { _ in false }) == 0, "a position past the end is safe")
check(ReadingText.nextToRender(from: 0, count: 5, isDone: { _ in true }) == nil, "it stops when all are done")

print("cleanup checks passed")
