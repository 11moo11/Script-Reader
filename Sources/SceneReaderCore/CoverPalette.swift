import Foundation

/// A colour, with components from 0 to 1.
public struct RGB: Equatable, Sendable {
    public var red, green, blue: Double

    public init(_ red: Double, _ green: Double, _ blue: Double) {
        (self.red, self.green, self.blue) = (red, green, blue)
    }

    private var linear: [Double] {
        [red, green, blue].map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
    }

    private init(linear: [Double]) {
        let c = linear.map { $0 <= 0.0031308 ? $0 * 12.92 : 1.055 * pow($0, 1 / 2.4) - 0.055 }
        self.init(c[0], c[1], c[2])
    }

    /// How bright it looks, as contrast is measured.
    public var luminance: Double { zip(linear, [0.2126, 0.7152, 0.0722]).reduce(0) { $0 + $1.0 * $1.1 } }

    /// From 1, the same, to 21, black on white.
    public func contrast(with other: RGB) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    var chroma: Double { max(red, green, blue) - min(red, green, blue) }

    /// The same hue, made darker or lighter until its luminance is in range.
    public func with(luminance range: ClosedRange<Double>) -> RGB {
        let now = luminance
        if now > range.upperBound { return RGB(linear: linear.map { $0 * range.upperBound / now }) }
        guard now < range.lowerBound else { return self }
        // Brighter first, and only then paler.
        let peak = linear.max() ?? 0
        let bright = peak > 0 ? linear.map { $0 * min(1 / peak, range.lowerBound / max(now, 1e-9)) } : [0, 0, 0]
        let reached = RGB(linear: bright).luminance
        guard reached < range.lowerBound - 1e-6 else { return RGB(linear: bright) }
        let white = (range.lowerBound - reached) / (1 - reached)
        return RGB(linear: bright.map { $0 + (1 - $0) * white })
    }

    public func mixed(with other: RGB, _ share: Double) -> RGB {
        RGB(red + (other.red - red) * share, green + (other.green - green) * share, blue + (other.blue - blue) * share)
    }

    /// With at least this difference between its strongest and weakest part.
    func strengthened(to least: Double) -> RGB {
        guard chroma > 0, chroma < least else { return self }
        let grey = (red + green + blue) / 3, gain = least / chroma
        func part(_ x: Double) -> Double { min(1, max(0, grey + (x - grey) * gain)) }
        return RGB(part(red), part(green), part(blue))
    }

    func distance(to other: RGB) -> Double {
        let d = [red - other.red, green - other.green, blue - other.blue]
        return d.reduce(0) { $0 + $1 * $1 }.squareRoot()
    }
}

/// The colours that make up a cover.
public struct CoverPalette: Equatable, Sendable {
    /// What most of the cover is.
    public let primary: RGB
    /// The most common colour that is clearly different.
    public let secondary: RGB
    /// The liveliest colour. A cover in greys has none.
    public let accent: RGB?

    /// From pixels of four bytes: red, green, blue and one that is ignored.
    public init?(pixels: [UInt8]) {
        // Similar pixels together, by their average colour.
        var bins: [Int: (sum: [Double], count: Double)] = [:]
        for i in stride(from: 0, to: pixels.count - 3, by: 4) {
            let key = (Int(pixels[i]) >> 5) << 6 | (Int(pixels[i + 1]) >> 5) << 3 | Int(pixels[i + 2]) >> 5
            var bin = bins[key] ?? ([0, 0, 0], 0)
            for c in 0..<3 { bin.sum[c] += Double(pixels[i + c]) / 255 }
            bin.count += 1
            bins[key] = bin
        }
        let total = bins.values.reduce(0) { $0 + $1.count }
        guard total > 0 else { return nil }
        let colours = bins.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.map { _, bin in
            (colour: RGB(bin.sum[0] / bin.count, bin.sum[1] / bin.count, bin.sum[2] / bin.count), share: bin.count / total)
        }
        // Shades of one colour fall into several bins, so neighbours count too.
        func weight(_ colour: RGB) -> Double {
            colours.reduce(0) { $0 + ($1.colour.distance(to: colour) < 0.15 ? $1.share : 0) }
        }
        let weighed = colours.map { (colour: $0.colour, share: weight($0.colour)) }
        let main = weighed.max { $0.share < $1.share }!.colour
        primary = main
        secondary = weighed.filter { $0.colour.distance(to: main) > 0.3 }.max { $0.share < $1.share }?.colour
            ?? main.mixed(with: main.luminance > 0.2 ? RGB(0, 0, 0) : RGB(1, 1, 1), 0.4)

        // A little of a vivid colour counts for more than a lot of a dull one.
        let lively = weighed.filter { $0.share > 0.004 && $0.colour.chroma > 0.05 }
            .max { $0.colour.chroma * pow($0.share, 0.25) < $1.colour.chroma * pow($1.share, 0.25) }?.colour
        accent = lively?.strengthened(to: 0.35)
    }
}
