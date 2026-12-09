import Foundation

enum SharedContainerError: LocalizedError {
    case unavailable
    case invalidToken
    case missingItem

    var errorDescription: String? {
        switch self {
        case .unavailable:
            return "No App Group container is available. Free re-signing may have stripped or renamed it."
        case .invalidToken:
            return "The import token is invalid."
        case .missingItem:
            return "The imported article could not be found in the shared container."
        }
    }
}

/// Reads and writes the App Group inbox.
///
/// Free-account re-signing tools rename the original App Group because group
/// names are globally unique. SideStore/Sideloadly record the replacement in
/// `ALTAppGroups`. The app and the extension can end up with different values,
/// so both sides try every candidate rather than trusting one.
enum SharedContainer {
    static let fallbackGroupID = "group.com.readaloud.app"

    static var candidateGroupIDs: [String] {
        let bundle = Bundle.main
        var candidates: [String] = []

        if let groups = bundle.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] {
            candidates.append(contentsOf: groups)
        }

        if let raw = bundle.object(forInfoDictionaryKey: "ALTAppGroups") as? String {
            candidates.append(contentsOf: raw.split(separator: ",").map(String.init))
        }

        if let group = bundle.object(forInfoDictionaryKey: "ReadAloudAppGroup") as? String {
            candidates.append(group)
        }

        candidates.append(fallbackGroupID)

        var seen = Set<String>()
        return candidates
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    static var groupID: String {
        candidateGroupIDs.first ?? fallbackGroupID
    }

    static var containerURL: URL? {
        containerURL(for: groupID)
    }

    static func containerURL(for group: String) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    static func save(_ payload: ImportPayload) throws -> String {
        let token = UUID().uuidString.lowercased()
        let data = try JSONEncoder().encode(payload)

        for group in candidateGroupIDs {
            guard let container = containerURL(for: group) else { continue }

            do {
                let directory = container.appendingPathComponent("Inbox", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let destination = directory.appendingPathComponent("\(token).json")
                try data.write(to: destination, options: [.atomic])
                UserDefaults(suiteName: group)?.set(token, forKey: "lastImportToken")
                return token
            } catch {
                continue
            }
        }

        throw SharedContainerError.unavailable
    }

    static func load(token: String) throws -> ImportPayload {
        guard isPlausibleToken(token) else {
            throw SharedContainerError.invalidToken
        }

        for group in candidateGroupIDs {
            guard let container = containerURL(for: group) else { continue }
            let source = container
                .appendingPathComponent("Inbox", isDirectory: true)
                .appendingPathComponent("\(token).json")

            guard FileManager.default.fileExists(atPath: source.path) else { continue }

            let data = try Data(contentsOf: source)
            let payload = try JSONDecoder().decode(ImportPayload.self, from: data)
            try? FileManager.default.removeItem(at: source)
            return payload
        }

        throw SharedContainerError.missingItem
    }

    static func latestToken() -> String? {
        for group in candidateGroupIDs {
            if let token = UserDefaults(suiteName: group)?.string(forKey: "lastImportToken") {
                return token
            }
        }
        return nil
    }

    private static func isPlausibleToken(_ token: String) -> Bool {
        token.count == 36 && token.allSatisfy { $0.isHexDigit || $0 == "-" }
    }
}
