// Run by CI: swiftc Sources/App/CleanupText.swift Sources/Core/ReadingText.swift Sources/Core/TidyText.swift Sources/Core/Series.swift Sources/Core/LongSentence.swift Sources/Core/Loudness.swift tools/check-cleanup/main.swift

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

let rules = Series(name: "News", site: "https://www.Example.com/news", titleWords: "art, weekly digest")
check(rules.matches(title: "Anything", host: "example.com"), "the site rule matches")
check(rules.matches(title: "Anything", host: "blog.example.com"), "and its subdomains")
check(!rules.matches(title: "Anything", host: "notexample.com"), "but not a look-alike")
check(rules.matches(title: "The Art of war", host: nil), "a title word matches in any case")
check(rules.matches(title: "My Weekly Digest: May", host: nil), "a phrase matches")
check(!rules.matches(title: "Start here", host: nil), "part of a word does not")
check(!Series(name: "Empty", titleWords: " , ").matches(title: "Anything", host: "example.com"), "no rule matches nothing")

let ids = [UUID(), UUID(), UUID()]
let queue = Series(name: "Queue", articleIDs: ids)
check(queue.next(after: nil, where: { _ in true }) == ids[0], "a series starts at the top")
check(queue.next(after: ids[0], where: { $0 != ids[1] }) == ids[2], "unplayable articles are skipped")
check(queue.next(after: ids[2], where: { _ in true }) == nil, "it stops at the end")

func pieces(_ text: String) -> [String] { LongSentence.pieces(of: text) }
check(pieces(sentence) == [sentence], "a short sentence is not split")
let proposal = "Although the committee had spent several months reviewing the proposal, its members could not agree on how the new funding should be divided among the schools."
check(pieces(proposal) == ["Although the committee had spent several months reviewing the proposal,", "its members could not agree on how the new funding should be divided among the schools."], "it splits after a comma")
let joined = "The committee had spent several months reviewing every part of the long proposal and its members still could not agree on it."
check(pieces(joined).last?.hasPrefix("and its members") == true, "without punctuation it splits before a joining word")
let dashed = "The committee had spent several months reviewing the proposal—every single page of it—before anyone on it said a word aloud."
check(pieces(dashed).first?.hasSuffix("—") == true, "it splits after a dash")
let endless = Array(repeating: "word", count: 100).joined(separator: " ")
check(pieces(endless).allSatisfy { $0.count <= LongSentence.limit && $0.count >= 30 }, "pieces are neither too long nor tiny")
check(pieces(endless).joined(separator: " ") == endless, "and no words are lost")
let unbroken = String(repeating: "a", count: 300)
check(pieces(unbroken) == [unbroken], "one giant word is left whole")

let quiet = [Float](repeating: 0, count: 5_000)
let clip = quiet + [0.5] + quiet
check(LongSentence.trimmingSilence(clip, leading: true, trailing: true).count == 2_401, "seam silence is trimmed")
check(LongSentence.trimmingSilence(clip, leading: false, trailing: false).count == clip.count, "outer silence stays")
check(LongSentence.trimmingSilence(quiet, leading: true, trailing: true).count == quiet.count, "all silence is safe")

func peak(_ samples: [Float]) -> Float { samples.map { abs($0) }.max() ?? 0 }
check(abs(peak(Loudness.boosted([0.05, -0.05])) - 0.158) < 0.001, "quiet speech is raised to the target")
check(abs(peak(Loudness.boosted([0.02, -0.02])) - 0.08) < 0.001, "the boost is capped")
check(peak(Loudness.boosted([Float](repeating: 0.05, count: 100) + [0.9, -1])) <= Loudness.ceiling, "peaks stay under the ceiling")
check(Loudness.boosted(quiet) == quiet, "silence stays silent")

print("cleanup checks passed")
