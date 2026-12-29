import AppKit
import PDFKit
import SceneReaderCore
import Vision

enum ImportError: LocalizedError {
    case unreadable, locked

    var errorDescription: String? {
        switch self {
        case .unreadable: return "That file couldn't be read."
        case .locked: return "That PDF is password protected. Save an unlocked copy and try again."
        }
    }
}

/// Extracts lines of text from a PDF (or a plain text file). Pages without a
/// text layer, such as photocopied scripts, are read with on-device OCR.
enum PDFImporter {

    static func lines(from url: URL, progress: @escaping (String) -> Void) throws -> [SourceLine] {
        if url.pathExtension.lowercased() == "txt" {
            let text = try String(contentsOf: url, encoding: .utf8)
            return text.components(separatedBy: .newlines).map { SourceLine($0) }
        }
        guard let document = PDFDocument(url: url) else { throw ImportError.unreadable }
        if document.isLocked { throw ImportError.locked }

        var result: [SourceLine] = []
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let text = page.string ?? ""
            if text.filter(\.isLetter).count >= 40 {
                result += textLines(page, index: index)
            } else {
                progress("Reading scanned page \(index + 1) of \(document.pageCount)…")
                result += ocrLines(page, index: index)
            }
        }
        return result
    }

    private static func textLines(_ page: PDFPage, index: Int) -> [SourceLine] {
        let box = page.bounds(for: .cropBox)
        let selections = page.selection(for: box)?.selectionsByLine() ?? []
        guard !selections.isEmpty else {
            return (page.string ?? "").components(separatedBy: .newlines)
                .map { SourceLine($0, page: index) }
        }

        // PDFKit sometimes splits one printed line (a speaker name and the
        // speech beside it) into pieces; join pieces on the same baseline.
        var rows: [(bounds: CGRect, text: String, italic: Int, total: Int)] = []
        for selection in selections {
            guard let text = selection.string?.replacingOccurrences(of: "\n", with: " "),
                  !text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            let bounds = selection.bounds(for: page)
            let (italic, total) = italicCount(selection.attributedString)
            if let last = rows.last,
               abs(last.bounds.midY - bounds.midY) < min(last.bounds.height, bounds.height) * 0.4,
               bounds.minX >= last.bounds.maxX - 2 {
                let gap = bounds.minX - last.bounds.maxX > bounds.height * 0.6 ? "  " : " "
                rows[rows.count - 1] = (last.bounds.union(bounds), last.text + gap + text,
                                        last.italic + italic, last.total + total)
            } else {
                rows.append((bounds, text, italic, total))
            }
        }
        return rows.map {
            SourceLine($0.text, page: index, isItalic: $0.total > 0 && $0.italic * 10 >= $0.total * 9)
        }
    }

    private static func italicCount(_ string: NSAttributedString?) -> (Int, Int) {
        guard let string else { return (0, 0) }
        var italic = 0, total = 0
        string.enumerateAttribute(.font, in: NSRange(location: 0, length: string.length)) { value, range, _ in
            let letters = (string.string as NSString).substring(with: range).filter(\.isLetter).count
            total += letters
            guard let font = value as? NSFont else { return }
            let name = font.fontName.lowercased()
            if font.fontDescriptor.symbolicTraits.contains(.italic)
                || name.contains("italic") || name.contains("oblique") {
                italic += letters
            }
        }
        return (italic, total)
    }

    private static func ocrLines(_ page: PDFPage, index: Int) -> [SourceLine] {
        let box = page.bounds(for: .cropBox)
        let turned = page.rotation % 180 != 0
        let size = CGSize(width: (turned ? box.height : box.width) * 2.5,
                          height: (turned ? box.width : box.height) * 2.5)
        let image = page.thumbnail(of: size, for: .cropBox)
        var rect = CGRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return [] }

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: cgImage).perform([request])

        // Vision's origin is bottom-left: read top to bottom, then left to right.
        var rows: [[VNRecognizedTextObservation]] = []
        for observation in (request.results ?? []).sorted(by: { $0.boundingBox.midY > $1.boundingBox.midY }) {
            if let first = rows.last?.first,
               abs(first.boundingBox.midY - observation.boundingBox.midY) < first.boundingBox.height * 0.5 {
                rows[rows.count - 1].append(observation)
            } else {
                rows.append([observation])
            }
        }
        return rows.map { row in
            let text = row.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
                .compactMap { $0.topCandidates(1).first?.string }
                .joined(separator: "  ")
            return SourceLine(text, page: index)
        }
    }
}
