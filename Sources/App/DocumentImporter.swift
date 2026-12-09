import Foundation
import PDFKit
import UniformTypeIdentifiers

struct ImportedDocument {
    let title: String
    let text: String
    let source: String
}

enum DocumentImportError: LocalizedError {
    case unsupported(String)
    case unreadable(String)
    case empty

    var errorDescription: String? {
        switch self {
        case .unsupported(let fileExtension):
            if fileExtension.isEmpty {
                return "That file type is not supported. Use PDF, Word (.docx) or plain text."
            }
            return ".\(fileExtension) files are not supported. Save the document as PDF or .docx first."
        case .unreadable(let message):
            return message
        case .empty:
            return "No readable text was found in that file."
        }
    }
}

/// Turns a PDF, a Word `.docx` or a plain-text file into article text.
///
/// The old binary `.doc` format needs a converter and is not supported; Word
/// can save as PDF or `.docx` in one step.
enum DocumentImporter {
    static var readableTypes: [UTType] {
        var types: [UTType] = [.pdf, .plainText]
        if let docx = UTType(filenameExtension: "docx") {
            types.append(docx)
        } else {
            types.append(UTType(importedAs: "org.openxmlformats.wordprocessingml.document"))
        }
        return types
    }

    static func load(from url: URL) throws -> ImportedDocument {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let fallbackTitle = url.deletingPathExtension().lastPathComponent

        switch url.pathExtension.lowercased() {
        case "pdf":
            return try loadPDF(url, fallbackTitle: fallbackTitle)
        case "docx":
            return try loadDocx(url, fallbackTitle: fallbackTitle)
        case "txt", "text", "md", "markdown":
            let data = try readData(url)
            guard let text = decodeText(data) else {
                throw DocumentImportError.unreadable("The text file is not UTF-8 or Latin-1.")
            }
            return try makeDocument(title: fallbackTitle, text: text, source: "text")
        default:
            throw DocumentImportError.unsupported(url.pathExtension)
        }
    }

    private static func loadPDF(_ url: URL, fallbackTitle: String) throws -> ImportedDocument {
        guard let document = PDFDocument(url: url) else {
            throw DocumentImportError.unreadable(
                "The PDF could not be opened. If it is password protected, remove the password first."
            )
        }
        guard !document.isLocked else {
            throw DocumentImportError.unreadable("The PDF is password protected. Remove the password and import it again.")
        }

        var pages: [String] = []
        for index in 0..<document.pageCount {
            if let text = document.page(at: index)?.string, !text.isEmpty {
                pages.append(text)
            }
        }

        let title = (document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String) ?? fallbackTitle
        return try makeDocument(title: title, text: pages.joined(separator: "\n\n"), source: "pdf")
    }

    private static func loadDocx(_ url: URL, fallbackTitle: String) throws -> ImportedDocument {
        let data = try readData(url)
        let archive: ZipArchive
        do {
            archive = try ZipArchive(data: data)
        } catch {
            throw DocumentImportError.unreadable(error.localizedDescription)
        }

        guard let documentData = try? archive.data(for: "word/document.xml") else {
            throw DocumentImportError.unreadable(
                "This .docx has no readable body. If it is password protected, remove the password first."
            )
        }

        let text = DocxTextExtractor.text(from: documentData)
        let title = docxTitle(from: archive) ?? fallbackTitle
        return try makeDocument(title: title, text: text, source: "docx")
    }

    private static func makeDocument(title: String, text: String, source: String) throws -> ImportedDocument {
        let cleaned = normalize(text)
        guard !cleaned.isEmpty else { throw DocumentImportError.empty }

        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return ImportedDocument(
            title: cleanTitle.isEmpty ? "Untitled document" : cleanTitle,
            text: cleaned,
            source: source
        )
    }

    private static func readData(_ url: URL) throws -> Data {
        do {
            return try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw DocumentImportError.unreadable("The file could not be read: \(error.localizedDescription)")
        }
    }

    private static func decodeText(_ data: Data) -> String? {
        String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    private static func normalize(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "[ \\t]+\\n", with: "\n", options: .regularExpression)
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func docxTitle(from archive: ZipArchive) -> String? {
        guard let data = try? archive.data(for: "docProps/core.xml"),
              let xml = String(data: data, encoding: .utf8),
              let range = xml.range(of: "<dc:title>.*?</dc:title>", options: [.regularExpression, .caseInsensitive])
        else {
            return nil
        }

        let raw = String(xml[range])
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return raw.isEmpty ? nil : raw
    }
}

/// Collects readable text from WordprocessingML. Paragraph ends become blank
/// lines so the sentence splitter keeps paragraph structure.
private final class DocxTextExtractor: NSObject, XMLParserDelegate {
    private var pieces: [String] = []
    private var collecting = false

    static func text(from data: Data) -> String {
        let extractor = DocxTextExtractor()
        let parser = XMLParser(data: data)
        parser.delegate = extractor
        guard parser.parse() else { return "" }
        return extractor.pieces.joined()
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        switch localName(elementName) {
        case "t":
            collecting = true
        case "tab":
            pieces.append("\t")
        case "br", "cr":
            pieces.append("\n")
        default:
            break
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        switch localName(elementName) {
        case "t":
            collecting = false
        case "p":
            pieces.append("\n\n")
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if collecting {
            pieces.append(string)
        }
    }

    private func localName(_ name: String) -> String {
        name.split(separator: ":").last.map(String.init) ?? name
    }
}
