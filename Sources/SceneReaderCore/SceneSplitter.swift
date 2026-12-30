import Foundation

/// Divides a script that has no ACT or SCENE headings.
///
/// Many one-act plays run without a break and mark each change of place only
/// with the lighting: "(Lights down on scene.)", "(Lights come up on IRENA.)".
enum SceneSplitter {

    private static let opens = Pattern(
        #"\b(?:lights?\s+(?:slowly\s+)?(?:comes?|goes|go|fades?)\s+(?:back\s+)?(?:up|in)\b|lights?\s+(?:rises?|up)\b|lights?\s+(?:flashes|flash)\s+on\b|(?:come|comes)\s+up\s+on\b|scene\s+(?:changes|shifts)|(?:years?|months?|weeks?|days?|hours?)\s+(?:later|earlier)\b|returns\s+to\s+the\s+lighted\s+area)"#,
        caseInsensitive: true)
    private static let closes = Pattern(
        #"\b(?:black\s?out|(?:lights?|scene)\s+(?:slowly\s+)?(?:(?:go|goes|fades?|dims?)(?:\s+(?:down|out|to\s+black))?|down|out)\b|curtain\s+falls|(?:in)?to\s+another\s+(?:lighted\s+)?area)"#,
        caseInsensitive: true)
    private static let lastDirection = Pattern(#"[(\[]([^()\[\]]*)[)\]]\s*$"#)

    /// Fewer speeches than this is a moment within a scene, not a scene.
    private static let minimumSpeeches = 8

    static func split(_ elements: [ScriptElement], pages: [Int: Int]) -> [ScriptScene] {
        var groups: [[ScriptElement]] = [[]]
        for element in elements {
            if element.kind == .direction, opens.matches(element.text) {
                groups.append([element])
                continue
            }
            groups[groups.count - 1].append(element)
            let ending = element.kind == .direction
                ? element.text : lastDirection.groups(element.text)?[1] ?? ""
            if closes.matches(ending) { groups.append([]) }
        }

        func speeches(_ g: [ScriptElement]) -> Int { g.filter { $0.kind == .dialogue }.count }
        var merged: [[ScriptElement]] = []
        for group in groups where !group.isEmpty {
            // A short passage, such as narration, leads into what follows it.
            if let last = merged.last, speeches(last) < minimumSpeeches {
                merged[merged.count - 1] += group
            } else {
                merged.append(group)
            }
        }
        if merged.count > 1, speeches(merged[merged.count - 1]) < minimumSpeeches {
            let tail = merged.removeLast()
            merged[merged.count - 1] += tail
        }
        return merged.enumerated().map { i, group in
            ScriptScene(id: i, title: merged.count == 1 ? "Whole script" : "Part \(i + 1)",
                        elements: group, page: group.first.flatMap { pages[$0.id] })
        }
    }
}
