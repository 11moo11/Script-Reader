import SceneReaderCore
import SwiftUI

/// Shares one line out between several people: click a word, and a new piece
/// begins there.
struct SplitLineView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.theme) private var theme
    let element: ScriptElement
    private let words: [String]
    /// Where each piece begins in `words`, and who says it.
    @State private var starts: [Start]
    /// The piece that is being given to someone new.
    @State private var naming: Int?
    @State private var newName = ""

    private struct Start: Equatable {
        var word: Int
        var speaker: String?
    }

    init(element: ScriptElement, pieces: [Correction.Piece]) {
        self.element = element
        var words: [String] = [], starts: [Start] = []
        for piece in pieces {
            starts.append(Start(word: words.count, speaker: piece.speaker))
            words += Correction.words(of: piece.text)
        }
        self.words = words
        _starts = State(initialValue: starts)
    }

    private func range(_ i: Int) -> Range<Int> { starts[i].word..<(i + 1 < starts.count ? starts[i + 1].word : words.count) }
    private func text(_ i: Int) -> String { words[range(i)].joined(separator: " ") }
    private func isSpoken(_ i: Int) -> Bool {
        ScriptParser.spoken(text(i), kind: .dialogue).contains { $0.isLetter || $0.isNumber }
    }

    /// Everyone in the play, and anyone new.
    private var names: [String] {
        let known = model.script?.charactersByName.map(\.name) ?? []
        return known + Set(starts.compactMap(\.speaker)).subtracting(known).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Split Line").font(.title2.bold())
                Text("Click the word where the next person starts, then choose who says each piece.")
                    .foregroundStyle(.secondary)
            }
            .padding(18)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(starts.indices, id: \.self, content: piece)
                }
                .padding(18)
            }
            Divider()
            HStack {
                if starts.count > 1 { Button("Join All") { starts = [starts[0]] } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    model.split(element, into: starts.indices.map { .init(speaker: starts[$0].speaker, text: text($0)) })
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!starts.indices.allSatisfy(isSpoken))
            }
            .padding(14)
        }
        .frame(width: 620, height: 540)
        .alert("New Role", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $newName)
            Button("Add", action: addRole)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Someone who isn't in the script yet. They get a voice of their own.")
        }
    }

    private func piece(_ i: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Menu {
                    Picker("Said by", selection: $starts[i].speaker) {
                        ForEach(names, id: \.self) {
                            Text($0 + ($0 == model.settings.myCharacter ? " (you)" : "")).tag(String?.some($0))
                        }
                    }
                    .pickerStyle(.inline)
                    Divider()
                    Button("New Role…") {
                        newName = ""
                        naming = i
                    }
                } label: { Text(starts[i].speaker ?? "") }
                    .fixedSize()
                    .help("Choose who says this piece")
                Spacer()
                if i > 0 {
                    Button { starts.remove(at: i) } label: { Label("Join with Piece Above", systemImage: "arrow.up.to.line") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(theme.accent)
                }
            }
            Flow {
                ForEach(range(i), id: \.self) { word in
                    SplitWord(text: words[word], canStart: word > starts[i].word) {
                        starts.insert(Start(word: word, speaker: starts[i].speaker), at: i + 1)
                    }
                }
            }
            if !isSpoken(i) {
                Text("Nothing is said in this piece. Join it with another.").font(.caption).foregroundStyle(.red)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }

    private func addRole() {
        let typed = newName.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let naming, starts.indices.contains(naming), !typed.isEmpty else { return }
        // Spelled as it is, if they're in the play after all.
        starts[naming].speaker = names.first { $0.lowercased() == typed.lowercased() } ?? typed.prefix(1).uppercased() + typed.dropFirst()
    }
}

private struct SplitWord: View {
    @Environment(\.theme) private var theme
    let text: String
    /// Whether a new piece can begin here.
    let canStart: Bool
    let start: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: start) {
            Text(text)
                .font(.system(.title3, design: .serif))
                .padding(.horizontal, 2.5)
                .padding(.vertical, 2)
                .overlay(alignment: .leading) {
                    if isHovered, canStart { Rectangle().fill(theme.accent).frame(width: 2) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(canStart)
        .onHover { isHovered = $0 }
        .accessibilityHint(canStart ? "Starts a new piece here" : "")
    }
}

/// Lays words out like a paragraph.
private struct Flow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let (places, height) = arrange(subviews, in: width)
        let used = zip(places, subviews).map { $0.x + $1.sizeThatFits(.unspecified).width }.max() ?? 0
        return CGSize(width: width.isFinite ? width : used, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (place, view) in zip(arrange(subviews, in: bounds.width).places, subviews) {
            view.place(at: CGPoint(x: bounds.minX + place.x, y: bounds.minY + place.y),
                       proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }

    private func arrange(_ views: Subviews, in width: CGFloat) -> (places: [CGPoint], height: CGFloat) {
        var places: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for view in views {
            // A long stage direction wraps within its own space.
            let size = view.sizeThatFits(ProposedViewSize(width: width.isFinite ? width : nil, height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += row
                row = 0
            }
            places.append(CGPoint(x: x, y: y))
            x += size.width
            row = max(row, size.height)
        }
        return (places, y + row)
    }
}
