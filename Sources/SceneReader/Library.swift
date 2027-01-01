import AppKit
import PDFKit
import SceneReaderCore
import SwiftUI

/// The shows found in the user's scripts folder.
@MainActor
final class Library: ObservableObject {
    @Published private(set) var productions: [Production] = []
    @Published private(set) var isScanning = false
    @Published private(set) var hasScanned = false
    @AppStorage("scriptsFolder") private(set) var folder = ""
    /// Names the user gave their shows, by path.
    @Published private var names = UserDefaults.standard.dictionary(forKey: "productionNames") as? [String: String] ?? [:]
    /// Scripts I opened from somewhere else, by path.
    @Published private var elsewhere = UserDefaults.standard.stringArray(forKey: "otherProductions") ?? []
    private var scan: Task<Void, Never>?

    private var readingAhead: Task<Void, Never>?

    var folderURL: URL? { folder.isEmpty ? nil : URL(fileURLWithPath: folder) }
    var folderName: String { folderURL?.lastPathComponent ?? "" }
    var folderExists: Bool { !folder.isEmpty && FileManager.default.fileExists(atPath: folder) }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Use This Folder"
        panel.message = "Choose the folder where you keep your scripts"
        panel.directoryURL = folderURL
        if panel.runModal() == .OK, let url = panel.url { use(url) }
    }

    func use(_ url: URL) {
        folder = url.path
        productions = []
        hasScanned = false
        refresh()
    }

    func refresh() {
        let folder = folderURL, others = elsewhere
        scan?.cancel()
        isScanning = true
        let known = Dictionary(productions.map { ($0.id, $0) }) { first, _ in first }
        scan = Task {
            let found = await Task.detached(priority: .userInitiated) {
                let inFolder = folder.map { Production.scripts(in: $0) } ?? []
                let paths = Set(inFolder.map(\.path))
                let added = others.filter { !paths.contains($0) && FileManager.default.fileExists(atPath: $0) }
                return (inFolder + added.map { URL(fileURLWithPath: $0) }).map { url in
                    known[url.path] ?? Production(url: url, title: Production.title(
                        fileName: url.deletingPathExtension().lastPathComponent,
                        embedded: PDFDocument(url: url)?.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String))
                }
            }.value
            guard !Task.isCancelled else { return }
            if found != productions { productions = found }
            isScanning = false
            hasScanned = true
            readAhead()
        }
    }

    /// Keeps a script from outside the folder with the other productions.
    func remember(_ url: URL) {
        guard !elsewhere.contains(url.path), !productions.contains(where: { $0.id == url.path }) else { return }
        elsewhere.append(url.path)
        UserDefaults.standard.set(elsewhere, forKey: "otherProductions")
        refresh()
    }

    func isElsewhere(_ production: Production) -> Bool { elsewhere.contains(production.id) }

    /// Leaves the file where it is.
    func forget(_ production: Production) {
        elsewhere.removeAll { $0 == production.id }
        UserDefaults.standard.set(elsewhere, forKey: "otherProductions")
        refresh()
    }

    /// Whether the productions are on screen, which is when to read ahead.
    var isShowing = false {
        didSet {
            if isShowing { readAhead() } else { readingAhead?.cancel() }
        }
    }

    /// Reads new scripts one by one, so that they open at once later.
    private func readAhead() {
        readingAhead?.cancel()
        guard isShowing, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        let urls = sorted.map(\.url)
        readingAhead = Task.detached(priority: .utility) {
            for url in urls {
                if Task.isCancelled { return }
                PDFImporter.readAhead(url)
            }
        }
    }

    var sorted: [Production] {
        productions.sorted { title($0).localizedStandardCompare(title($1)) == .orderedAscending }
    }

    func title(_ production: Production) -> String { names[production.id] ?? production.title }

    /// The name of a script that may not be in the folder.
    func title(of url: URL) -> String {
        names[url.path] ?? productions.first { $0.id == url.path }?.title
            ?? Production.title(fileName: url.deletingPathExtension().lastPathComponent, embedded: nil)
    }

    /// An empty name goes back to the original.
    func rename(_ production: Production, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        names[production.id] = name.isEmpty || name == production.title ? nil : name
        UserDefaults.standard.set(names, forKey: "productionNames")
    }
}

/// Draws first pages one at a time and keeps them.
actor Covers {
    static let shared = Covers()
    private var images: [URL: CGImage] = [:]

    func cover(of url: URL) -> CGImage? {
        if let image = images[url] { return image }
        guard let page = PDFDocument(url: url)?.page(at: 0) else { return nil }
        let thumbnail = page.thumbnail(of: CGSize(width: 480, height: 640), for: .cropBox)
        var rect = CGRect(origin: .zero, size: thumbnail.size)
        images[url] = thumbnail.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        return images[url]
    }
}

struct CoverView: View {
    let url: URL
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        ZStack(alignment: .bottom) {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.primary.opacity(0.12)))
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
            } else {
                RoundedRectangle(cornerRadius: 4)
                    .fill(failed ? AnyShapeStyle(Color(red: 0.36, green: 0.12, blue: 0.20).gradient) : AnyShapeStyle(.quaternary))
                    .overlay {
                        if failed { Image(systemName: "theatermasks").font(.largeTitle).foregroundStyle(.white.opacity(0.7)) }
                    }
            }
        }
        .aspectRatio(3 / 4, contentMode: .fit)
        .task(id: url) {
            image = await Covers.shared.cover(of: url)
            failed = image == nil
        }
    }
}

/// The productions, standing on a stage.
struct LibraryView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var library: Library
    @EnvironmentObject var installer: VoiceInstaller
    @Environment(\.controlActiveState) private var activity
    @State private var renaming: Production?
    @State private var newName = ""
    @State private var began = Date()
    /// The curtain has finished opening.
    @State private var isOpen = false
    @State private var aim = 0.5
    @State private var firmness = 0.0
    /// The first production in view.
    @State private var position: String?

    private static let gap = 30.0
    private static let labelHeight = 66.0

    /// Nothing moves behind other windows.
    private var isPaused: Bool { isOpen && activity == .inactive }

    var body: some View {
        GeometryReader { area in
            ZStack {
                StageBackdrop(layer: .room, began: began, isPaused: isPaused, aim: aim, firmness: firmness)
                if !library.sorted.isEmpty { lineUp(in: area.size) }
                StageBackdrop(layer: .curtains, began: began, isPaused: isPaused)
                if !library.sorted.isEmpty { arrows(in: area.size) }
                if library.sorted.isEmpty { empty.padding(.bottom, area.size.height * 0.2) }
                VStack(spacing: 4) {
                    Spacer()
                    Text("Productions").font(.system(size: 30, weight: .semibold, design: .serif)).foregroundStyle(.white)
                        .accessibilityAddTraits(.isHeader)
                    if installer.installing != nil || installer.problem != nil {
                        InstallProgress().padding(.top, 6)
                    } else if !library.sorted.isEmpty {
                        Text("Choose a show to rehearse").foregroundStyle(.white.opacity(0.65))
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 22)
            }
        }
        // Measured with the title bar, like the stage itself.
        .ignoresSafeArea()
        .coordinateSpace(name: "stage")
        .environment(\.colorScheme, .dark)
        .task {
            try? await Task.sleep(for: .seconds(2.2))
            isOpen = true
        }
        .onAppear {
            library.isShowing = true
            library.refresh()
        }
        .onDisappear { library.isShowing = false }
        // Scripts may have been added in the Finder meanwhile.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            library.refresh()
        }
        .alert("Name of the show", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { if let renaming { library.rename(renaming, to: newName) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: - Productions

    /// How the productions fit on the stage.
    private struct Fit {
        let inset: Double, room: Double, height: Double, perPage: Int, overflows: Bool

        init(_ shows: Int, in size: CGSize) {
            let count = Double(shows)
            inset = size.width * StageBackdrop.layout.side + 26
            room = size.width - inset * 2
            // As large as the stage allows, smaller to fit more, but not tiny.
            let fitting = (room - LibraryView.gap * (count - 1)) / count / 0.75
            height = max(size.height * 0.30, min(size.height * 0.42, fitting))
            let step = height * 0.75 + LibraryView.gap
            overflows = step * count - LibraryView.gap > room + 1
            perPage = max(1, Int((room + LibraryView.gap) / step))
        }
    }

    private func lineUp(in size: CGSize) -> some View {
        let shows = library.sorted, fit = Fit(shows.count, in: size)
        let whole = fit.height + Self.labelHeight + 20
        return ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: Self.gap) {
                ForEach(shows) { cell($0, height: fit.height, stageWidth: size.width) }
            }
            .scrollTargetLayout()
            .padding(.top, 20)
            .frame(minWidth: fit.room, alignment: .center)
        }
        .scrollIndicators(.never)
        .scrollClipDisabled()
        .scrollPosition(id: $position, anchor: .leading)
        .contentMargins(.horizontal, fit.inset, for: .scrollContent)
        .frame(height: whole)
        // The bottoms of the covers rest on the floor.
        .position(x: size.width / 2, y: size.height * StageBackdrop.layout.standing - fit.height - 20 + whole / 2)
    }

    /// In front of the curtains, for when there are more than fit.
    @ViewBuilder private func arrows(in size: CGSize) -> some View {
        let shows = library.sorted, fit = Fit(shows.count, in: size)
        if fit.overflows {
            HStack {
                arrow("chevron.left", "Earlier productions", by: -fit.perPage, in: shows, fit.perPage)
                Spacer()
                arrow("chevron.right", "More productions", by: fit.perPage, in: shows, fit.perPage)
            }
            .padding(.horizontal, size.width * StageBackdrop.layout.side / 2 - 18)
            .position(x: size.width / 2, y: size.height * StageBackdrop.layout.standing - fit.height / 2)
        }
    }

    private func arrow(_ symbol: String, _ label: String, by step: Int, in shows: [Production], _ perPage: Int) -> some View {
        let now = shows.firstIndex { $0.id == position } ?? 0
        let next = min(max(0, now + step), max(0, shows.count - perPage))
        return Button { withAnimation(.easeInOut(duration: 0.5)) { position = shows[next].id } } label: {
            Image(systemName: symbol).font(.title3.bold()).foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(.black.opacity(0.55), in: Circle())
        }
        .buttonStyle(.plain)
        .opacity(next == now ? 0.35 : 1)
        .disabled(next == now)
        .accessibilityLabel(label)
    }

    private func cell(_ production: Production, height: Double, stageWidth: Double) -> some View {
        Button { model.open(production.url) } label: {
            ProductionCell(title: library.title(production), url: production.url,
                           role: AppModel.savedRole(for: production.url), height: height, labelHeight: Self.labelHeight)
        }
        .buttonStyle(.plain)
        .environment(\.click, .page)
        // The lights follow the pointer from show to show.
        .onContinuousHover(coordinateSpace: .named("stage")) { phase in
            withAnimation(.easeOut(duration: 0.5)) {
                if case .active(let point) = phase { (aim, firmness) = (point.x / stageWidth, 1) } else { firmness = 0 }
            }
        }
        .contextMenu {
            Button("Open") { model.open(production.url) }
            Button("Rename…") {
                newName = library.title(production)
                renaming = production
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([production.url]) }
            if library.isElsewhere(production) {
                Button("Remove from Productions") { library.forget(production) }
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            if library.folderExists, !library.hasScanned {
                ProgressView()
            } else {
                Text(library.folder.isEmpty ? "Where are your scripts?"
                     : library.folderExists ? "No PDFs in “\(library.folderName)” yet"
                     : "“\(library.folderName)” can't be found").font(.title2)
                Text(library.folderExists ? "Scripts you add there show up here. You can also drop one on this window."
                     : "Choose the folder where you keep them, or drop a script on this window.")
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
                // Otherwise the folder is changed in Settings.
                if !library.folderExists { Button("Choose Folder…") { library.chooseFolder() }.controlSize(.large) }
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: 420)
        .padding(24)
    }
}

/// A show's cover standing on the floor, with its name below.
private struct ProductionCell: View {
    let title: String
    let url: URL
    let role: String?
    let height: Double
    let labelHeight: Double
    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 0) {
            CoverView(url: url)
                .frame(width: height * 0.75, height: height)
                .background(alignment: .bottom) {
                    Ellipse().fill(.black.opacity(0.45)).frame(width: height * 0.82, height: height * 0.07).offset(y: height * 0.035)
                }
                .scaleEffect(isHovered ? 1.04 : 1, anchor: .bottom)
                .animation(.easeOut(duration: 0.15), value: isHovered)
            VStack(spacing: 2) {
                Text(title).font(.headline).lineLimit(2).multilineTextAlignment(.center)
                if let role { Text(role).font(.caption).foregroundStyle(.white.opacity(0.7)) }
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.8), radius: 3)
            .padding(.top, 12)
            .frame(width: height * 0.75 + 20, height: labelHeight, alignment: .top)
        }
        .frame(width: height * 0.75)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
    }
}
