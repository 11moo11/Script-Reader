import AppKit
import CoreImage
import CryptoKit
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
        let saved = savedReading(of: url)
        if let saved, let data = try? Data(contentsOf: saved),
           let lines = try? JSONDecoder().decode([SourceLine].self, from: data) { return lines }

        var result: [SourceLine] = []
        var stored: [Int: Range<Int>] = [:]  // page -> its lines, where the PDF had text
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let text = page.string ?? ""
            if text.filter(\.isLetter).count >= 40 {
                let start = result.count
                result += textLines(page, index: index)
                stored[index] = start..<result.count
            } else {
                progress("Reading scanned page \(index + 1) of \(document.pageCount)…")
                result += ocrLines(page, index: index)
            }
        }

        // Text stored in a scanned PDF was read by a machine once already.
        // Read doubtful pages again, and correct the words that make no sense.
        let repair = ScanRepair(document: result, isWord: Dictionary().contains)
        for (index, range) in stored.sorted(by: { $0.key < $1.key }) where repair.isDoubtful(Array(result[range])) {
            guard let page = document.page(at: index), isScan(page) else { continue }
            progress("Checking scanned page \(index + 1) of \(document.pageCount)…")
            let reading = autoreleasepool { ocrLines(page, index: index).map(\.text) }
            // Lines are corrected in place, so the ranges stay valid.
            result.replaceSubrange(range, with: repair.repair(Array(result[range]), with: reading))
        }
        if let saved, let data = try? JSONEncoder().encode(result) {
            try? FileManager.default.createDirectory(at: saved.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: saved, options: .atomic)
        }
        return result
    }

    /// Where the finished reading of a PDF is kept, as scans take a while.
    /// Changing the file or updating the app gives a new name.
    private static func savedReading(of url: URL) -> URL? {
        func stamp(_ file: URL?) -> String? {
            guard let file, let a = try? FileManager.default.attributesOfItem(atPath: file.path),
                  let date = a[.modificationDate] as? Date, let size = a[.size] as? Int else { return nil }
            return "\(file.path)|\(date.timeIntervalSince1970)|\(size)"
        }
        guard let script = stamp(url), let app = stamp(Bundle.main.executableURL),
              let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let name = SHA256.hash(data: Data((script + app).utf8)).map { String(format: "%02x", $0) }.joined()
        return caches.appendingPathComponent("SceneReader/readings/\(name).json")
    }

    /// Spelling lookups, remembered. The spell checker belongs to the main thread.
    private final class Dictionary {
        private var known: [String: Bool] = [:]

        func contains(_ word: String) -> Bool {
            if let answer = known[word] { return answer }
            let check = {
                NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: "en", wrap: false,
                                                    inSpellDocumentWithTag: 0, wordCount: nil).length == 0
            }
            let answer = Thread.isMainThread ? check() : DispatchQueue.main.sync(execute: check)
            known[word] = answer
            return answer
        }
    }

    /// Scans are pages with a picture on them; a script exported from a word
    /// processor is all text and needs no second reading.
    private static func isScan(_ page: PDFPage) -> Bool {
        guard let resources = page.pageRef?.dictionary.flatMap({ dictionary -> CGPDFDictionaryRef? in
            var found: CGPDFDictionaryRef?
            var node: CGPDFDictionaryRef? = dictionary
            // Resources can be inherited from the page's parents.
            while let current = node, !CGPDFDictionaryGetDictionary(current, "Resources", &found) {
                var parent: CGPDFDictionaryRef?
                node = CGPDFDictionaryGetDictionary(current, "Parent", &parent) ? parent : nil
            }
            return found
        }) else { return false }
        var objects: CGPDFDictionaryRef?
        return CGPDFDictionaryGetDictionary(resources, "XObject", &objects)
            && objects.map { CGPDFDictionaryGetCount($0) > 0 } == true
    }

    /// The first page, heavily blurred, as a backdrop for the reading view.
    /// Blurring a small copy once is far cheaper than a live blur effect.
    static func backdrop(from url: URL) -> CGImage? {
        guard url.pathExtension.lowercased() == "pdf",
              let page = PDFDocument(url: url)?.page(at: 0) else { return nil }
        let thumbnail = page.thumbnail(of: CGSize(width: 400, height: 400), for: .cropBox)
        var rect = CGRect(origin: .zero, size: thumbnail.size)
        guard let image = thumbnail.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        let input = CIImage(cgImage: image)
        let context = CIContext(options: [.workingColorSpace: NSNull()])

        // Bring white pages down and dark covers up to the same muted level,
        // so that white text always reads well and the page still shows.
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(input.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: input.extent)]),
                       toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBA8, colorSpace: nil)
        let average = (0.3 * Double(pixel[0]) + 0.59 * Double(pixel[1]) + 0.11 * Double(pixel[2])) / 255
        let gain = min(2.5, 0.3 / max(0.02, average))
        let result = input
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.6])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: gain, y: 0, z: 0), "inputGVector": CIVector(x: 0, y: gain, z: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: gain)])
            .applyingFilter("CIColorClamp", parameters: ["inputMaxComponents": CIVector(x: 0.5, y: 0.5, z: 0.5, w: 1)])
            .clampedToExtent()
            .applyingGaussianBlur(sigma: Double(image.width) * 0.05)
        return context.createCGImage(result, from: input.extent)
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
