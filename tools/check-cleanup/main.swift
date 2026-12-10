// Run by CI: swiftc Sources/App/CleanupText.swift Sources/Core/ReadingText.swift Sources/Core/TidyText.swift tools/check-cleanup/main.swift

import Foundation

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

let flowing = Array(repeating: sentence, count: 40).joined(separator: " ")
let cut = CleanupText.blocks(from: flowing, limit: 500)
check(cut.allSatisfy { $0.count <= 500 && $0.hasSuffix(".") }, "a long paragraph is cut after sentences")
check(cut.joined(separator: " ") == flowing, "and loses nothing")

let done: Set = [2, 3]
check(ReadingText.nextToRender(from: 2, count: 5, isDone: done.contains) == 4, "rendering starts at the listener")
check(ReadingText.nextToRender(from: 4, count: 5, isDone: [4].contains) == 0, "then wraps to the skipped start")
check(ReadingText.nextToRender(from: 9, count: 5, isDone: { _ in false }) == 0, "a position past the end is safe")
check(ReadingText.nextToRender(from: 0, count: 5, isDone: { _ in true }) == nil, "it stops when all are done")

func tidy(_ text: String, pdf: Bool = false) -> String { TidyText.tidy(text, isPDF: pdf) }

let paragraphs = "First paragraph.\n\nSecond paragraph."
check(tidy(paragraphs) == paragraphs, "normal paragraphs are unchanged")
check(tidy("One wrapped\r\nline.\n  \nNext.") == "One wrapped line.\n\nNext.", "wrapped lines join, blank lines stay")
check(tidy("An exam-\nple of a Smith-\nJones case.") == "An example of a Smith- Jones case.", "split words rejoin")
check(tidy("Known [12] facts [1, 2] here [3–5].") == "Known facts here.", "citations are removed")
check(tidy("The ﬁrst ﬂoor.") == "The first floor.", "ligatures are replaced")

let pdf = "My Header\nThe text goes\n12\n\nMy Header\non and\nPage 3 of 10\n\nMy Header\non.\n- 4 -"
check(tidy(pdf, pdf: true) == "The text goes on and on.", "page numbers and headers are removed from PDFs")
check(tidy("It ended.\n\nNext page.", pdf: true) == "It ended.\n\nNext page.", "PDF paragraph breaks stay")
check(tidy("Born in\n1984") == "Born in 1984", "other sources keep bare numbers")
check(tidy(tidy(pdf, pdf: true), pdf: true) == tidy(pdf, pdf: true), "tidying twice changes nothing")

print("cleanup checks passed")
