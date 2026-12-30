import SceneReaderCore
import SwiftUI

/// The search in Script view, which goes on from one part to the next.
@MainActor
final class LineFinder: ObservableObject {
    weak var model: AppModel?
    @Published var query = "" { didSet { if query != oldValue { look() } } }
    @Published private(set) var search = LineSearch("")
    @Published private(set) var hits: [(scene: Int, line: Int)] = []
    /// The line I'm at, by its number in the play.
    @Published private(set) var target: Int?

    private var index: LineSearch.Index?
    /// What the index was made from, which corrections change.
    private var indexed: Script?

    private var scene: Int { model?.settings.sceneID ?? 0 }

    /// "2 of 7", or where else to look.
    var count: String {
        if hits.isEmpty { return search.isEmpty ? "" : "None" }
        if let i = hits.firstIndex(where: { $0.line == target }) { return "\(i + 1) of \(hits.count)" }
        return "\(hits.count) elsewhere"
    }

    private func findHits() -> [(scene: Int, line: Int)] {
        guard let script = model?.script, !search.isEmpty else { return [] }
        if indexed != script {
            indexed = script
            index = LineSearch.Index(script)
        }
        return index.map(search.lines(in:)) ?? []
    }

    /// Typing stays in this part. Only moving on leaves it.
    private func look() {
        search = LineSearch(query)
        hits = findHits()
        target = hits.first { $0.scene == scene }?.line
    }

    func move(by change: Int) {
        // Lines may have been corrected since.
        hits = findHits()
        guard !hits.isEmpty else { return target = nil }
        let next: Int
        if let i = hits.firstIndex(where: { $0.line == target && $0.scene == scene }) {
            next = (i + change + hits.count) % hits.count
        } else if change > 0 {
            next = hits.firstIndex { $0.scene >= scene } ?? 0
        } else {
            next = hits.lastIndex { $0.scene <= scene } ?? hits.count - 1
        }
        if hits[next].scene != scene { model?.settings.sceneID = hits[next].scene }
        target = hits[next].line
    }
}
