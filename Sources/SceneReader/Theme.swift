import SceneReaderCore
import SwiftUI

/// How a production looks, in the colours of its cover. Every colour is kept
/// light or dark enough for what is written on it.
struct Theme: Equatable {
    private let palette: CoverPalette?
    private let isDark: Bool

    /// Without a palette, or with a plain page for a cover, the Mac's own colours.
    init(_ palette: CoverPalette? = nil, isDark: Bool = false) {
        // Black on white is a page, not a design.
        self.palette = palette.flatMap { $0.accent == nil && $0.primary.luminance > 0.8 ? nil : $0 }
        self.isDark = isDark
    }

    private var lively: RGB? { palette.map { $0.accent ?? $0.secondary } }

    /// For words and symbols on a page.
    var accent: Color {
        lively.map { Color($0.with(luminance: isDark ? 0.36...0.8 : 0.02...0.14)) } ?? .accentColor
    }

    /// For buttons and switches, which have white on them.
    var fill: Color { lively.map { Color($0.with(luminance: 0.13...0.18)) } ?? .accentColor }

    /// My words as they are heard, on a dark page.
    var spotlight: Color? { palette?.accent.map { Color($0.with(luminance: 0.55...0.8)) } }

    var page: Color { tinted(0.10) ?? Color(nsColor: .windowBackgroundColor) }
    var paper: Color { tinted(0.05) ?? Color(nsColor: .textBackgroundColor) }
    var sidebar: Color { tinted(0.20) ?? Color(nsColor: .controlBackgroundColor) }

    private func tinted(_ share: Double) -> Color? {
        palette.map {
            // A black or white cover has no hue to give, so its next colour does.
            let hue = $0.primary.luminance < 0.02 || $0.primary.luminance > 0.8 ? $0.secondary : $0.primary
            return isDark ? Color(RGB(0.10, 0.10, 0.10).mixed(with: hue.with(luminance: 0.05...0.2), share))
                : Color(RGB(1, 1, 1).mixed(with: hue.with(luminance: 0.3...0.6), share))
        }
    }

    /// Behind a title, which is white.
    var banner: LinearGradient? {
        palette.map {
            LinearGradient(colors: [Color($0.primary.with(luminance: 0.008...0.11)), Color($0.secondary.with(luminance: 0.03...0.11))],
                           startPoint: .leading, endPoint: .trailing)
        }
    }
}

private extension Color {
    init(_ colour: RGB) { self.init(.sRGB, red: colour.red, green: colour.green, blue: colour.blue) }
}

private struct ThemeKey: EnvironmentKey { static let defaultValue = Theme() }

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeKey.self] }
        set { self[ThemeKey.self] = newValue }
    }
}

/// Puts a production's colours on everything inside.
private struct Themed: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let palette: CoverPalette?

    func body(content: Content) -> some View {
        let theme = Theme(palette, isDark: scheme == .dark)
        content.environment(\.theme, theme).tint(theme.fill)
    }
}

/// The strip across the top of a page, in the cover's colours.
private struct Banner: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        if let banner = theme.banner {
            content.background(banner).environment(\.colorScheme, .dark)
        } else {
            content
        }
    }
}

extension View {
    func themed(_ palette: CoverPalette?) -> some View { modifier(Themed(palette: palette)) }
    func banner() -> some View { modifier(Banner()) }
}
