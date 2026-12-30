import Foundation

/// A script in the user's scripts folder.
public struct Production: Identifiable, Equatable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let title: String

    public init(url: URL, title: String) {
        self.url = url
        self.title = title
    }

    /// The PDFs in `folder` and the folders just inside it, for people who
    /// keep each show in its own. Stops early in case someone picks their
    /// whole disk.
    public static func scripts(in folder: URL, depth: Int = 2, limit: Int = 300) -> [URL] {
        var found: [URL] = []
        var folders = [(folder, 0)]
        while !folders.isEmpty, found.count < limit {
            let (current, level) = folders.removeFirst()
            let items = (try? FileManager.default.contentsOfDirectory(
                at: current, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                options: .skipsHiddenFiles)) ?? []
            for item in items.sorted(by: { $0.path < $1.path }) {
                let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                if values?.isDirectory == true {
                    if level < depth, values?.isPackage != true { folders.append((item, level + 1)) }
                } else if item.pathExtension.lowercased() == "pdf" {
                    found.append(item)
                }
            }
        }
        return Array(found.prefix(limit))
    }

    /// The name of the show: the file's name if it reads like one, else the
    /// title stored in the PDF, as with "ineversawanother00rasp_2.pdf".
    public static func title(fileName: String, embedded: String?) -> String {
        let plain = tidy(fileName)
        if readsLikeTitle(plain) { return plain }
        if let embedded, let title = usable(embedded) { return title }
        return plain
    }

    private static func tidy(_ name: String) -> String {
        var text = name.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "+", with: " ")
        if !text.contains(" ") {
            text = text.replacingOccurrences(of: "-", with: " ")
            // "WaitUntilDark"
            text = text.replacingOccurrences(of: "(?<=\\p{Ll})(?=\\p{Lu})", with: " ", options: .regularExpression)
        }
        // "Hamlet (1)", "Hamlet final script"
        for ending in ["\\s*\\(\\d+\\)$", "(?i)[\\s-]+(full |final )?(script|copy|scan|scanned|final)$"] {
            let shorter = text.replacingOccurrences(of: ending, with: "", options: .regularExpression)
            if !shorter.trimmingCharacters(in: .whitespaces).isEmpty { text = shorter }
        }
        text = text.split(separator: " ").joined(separator: " ")
        return capitalized(text)
    }

    private static func readsLikeTitle(_ text: String) -> Bool {
        let words = text.split(separator: " ")
        // A long run of letters is several words stuck together; letters
        // mixed with digits are a catalogue number.
        return !words.isEmpty && words.allSatisfy { word in
            word.count <= 15 && !(word.contains(where: \.isNumber) && word.contains(where: \.isLetter))
        } && text.contains(where: \.isLetter)
    }

    private static func usable(_ embedded: String) -> String? {
        var title = embedded.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = title.lowercased()
        if ["untitled", "microsoft word", "scan", "document", "adobe"].contains(where: lower.hasPrefix) { return nil }
        if [".pdf", ".doc", ".docx", ".indd", ".qxd", ".tif"].contains(where: lower.hasSuffix) { return nil }
        // Libraries write "Hamlet : a tragedy in five acts" and "Hamlet / by …".
        for mark in [" : ", " / ", " ; "] {
            if let cut = title.range(of: mark) { title = String(title[..<cut.lowerBound]) }
        }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: " .:;/"))
        guard title.filter(\.isLetter).count >= 2 else { return nil }
        return capitalized(title)
    }

    private static let small: Set<String> = ["a", "an", "the", "and", "or", "but", "of", "in", "on", "at",
                                             "to", "for", "by", "with", "from"]

    /// Title capitals, unless the name already has its own.
    private static func capitalized(_ text: String) -> String {
        let words = text.split(separator: " ").map(String.init)
        let capitals = words.filter { $0.first?.isUppercase == true }.count
        guard capitals <= max(1, words.count / 3) || text == text.uppercased() else { return text }
        return words.enumerated().map { i, word in
            let lower = word.lowercased()
            if i > 0, i < words.count - 1, small.contains(lower) { return lower }
            return lower.prefix(1).uppercased() + lower.dropFirst()
        }.joined(separator: " ")
    }
}
