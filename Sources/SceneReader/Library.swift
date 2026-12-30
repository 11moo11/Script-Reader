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
        guard let folder = folderURL else { return }
        scan?.cancel()
        isScanning = true
        let known = Dictionary(productions.map { ($0.id, $0) }) { first, _ in first }
        scan = Task {
            let found = await Task.detached(priority: .userInitiated) {
                Production.scripts(in: folder).map { url in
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
        ZStack {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.primary.opacity(0.12)))
                    .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
            } else {
                RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                    .overlay {
                        if failed { Image(systemName: "theatermasks").font(.largeTitle).foregroundStyle(.secondary) }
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

struct LibraryView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var library: Library
    @EnvironmentObject var installer: VoiceInstaller
    @State private var renaming: Production?
    @State private var newName = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Productions").font(.largeTitle.bold())
                Spacer()
                Button("Open Script…") { model.chooseFile() }
                if library.folderExists {
                    Button("Change Folder…") { library.chooseFolder() }
                        .help("Now showing “\(library.folderName)”")
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, 22)
            .padding(.bottom, 12)
            if library.sorted.isEmpty { empty } else { grid }
            if installer.installing != nil || installer.problem != nil {
                Divider()
                InstallProgress().padding(12).frame(maxWidth: .infinity, alignment: .leading)
            }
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

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 200), spacing: 28, alignment: .top)], spacing: 28) {
                ForEach(library.sorted) { production in
                    Button { model.open(production.url) } label: {
                        ProductionCell(title: library.title(production), url: production.url,
                                       role: AppModel.savedCharacter(for: production.url))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Open") { model.open(production.url) }
                        Button("Rename…") {
                            newName = library.title(production)
                            renaming = production
                        }
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([production.url]) }
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
        }
    }

    @ViewBuilder private var empty: some View {
        VStack(spacing: 14) {
            if library.folderExists, !library.hasScanned {
                ProgressView()
            } else {
                Image(systemName: "theatermasks").font(.system(size: 56)).foregroundStyle(.secondary)
                Text(library.folder.isEmpty ? "Where are your scripts?"
                     : library.folderExists ? "No PDFs in “\(library.folderName)” yet"
                     : "“\(library.folderName)” can't be found").font(.title2)
                Text(library.folderExists ? "Scripts you add there show up here. You can also drop one on this window."
                     : "Choose the folder where you keep them, or drop a script on this window.")
                    .foregroundStyle(.secondary)
                Button("Choose Folder…") { library.chooseFolder() }.controlSize(.large)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }
}

private struct ProductionCell: View {
    let title: String
    let url: URL
    let role: String?
    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 8) {
            CoverView(url: url)
                .scaleEffect(isHovered ? 1.03 : 1)
                .animation(.easeOut(duration: 0.15), value: isHovered)
            VStack(spacing: 2) {
                Text(title).font(.headline).lineLimit(2).multilineTextAlignment(.center)
                if let role { Text("Playing \(role)").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
    }
}
