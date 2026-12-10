import Foundation

/// The cleanup every new article gets. Foundation only, so CI can run
/// tools/check-cleanup against it. Running it twice changes nothing more.
enum TidyText {
    /// Page numbers and running headers are only removed from PDFs, because
    /// elsewhere a bare number or a repeated line is usually real content.
    static func tidy(_ text: String, isPDF: Bool) -> String {
        var source = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            // Citation markers: [12], [1, 2], [3–5].
            .replacingOccurrences(
                of: #"[ \t]*\[\d{1,3}(\s*[,–-]\s*\d{1,3})*\]"#, with: "", options: .regularExpression
            )
        for (ligature, letters) in [("ﬀ", "ff"), ("ﬁ", "fi"), ("ﬂ", "fl"), ("ﬃ", "ffi"), ("ﬄ", "ffl")] {
            source = source.replacingOccurrences(of: ligature, with: letters)
        }

        var lines = source.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        if isPDF {
            // shortcut: also drops real repeats such as refrains; compare page positions if that bites.
            let counts = Dictionary(lines.map { ($0, 1) }, uniquingKeysWith: +)
            lines.removeAll { line in
                !line.isEmpty && (isPageNumber(line) || (line.count < 60 && counts[line, default: 0] >= 3))
            }
        }

        var paragraphs: [String] = []
        var current = ""
        var afterBlank = false
        for line in lines {
            if line.isEmpty {
                afterBlank = true
                continue
            }
            // A PDF page break looks like a blank line but can fall mid-sentence.
            if afterBlank, !current.isEmpty,
               !(isPDF && line.first?.isLowercase == true && !endsSentence(current)) {
                paragraphs.append(current)
                current = ""
            }
            afterBlank = false
            if current.isEmpty {
                current = line
            } else if let last = current.last, "-‐".contains(last),
                      current.dropLast().last?.isLetter == true, line.first?.isLowercase == true {
                // shortcut: "well-\nknown" becomes "wellknown"; needs a dictionary to tell apart.
                current.removeLast()
                current += line
            } else {
                current += " " + line
            }
        }
        if !current.isEmpty { paragraphs.append(current) }
        return paragraphs.joined(separator: "\n\n")
    }

    private static func endsSentence(_ text: String) -> Bool {
        let last = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"”’)")).last
        return last.map { ".!?…:".contains($0) } ?? false
    }

    /// "12", "- 12 -", "Page 3 of 10".
    private static func isPageNumber(_ line: String) -> Bool {
        line.range(
            of: #"^[-–— ]*(page\s*)?\d{1,4}(\s*(of|/)\s*\d{1,4})?[-–— ]*$"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }
}
