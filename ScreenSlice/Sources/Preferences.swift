import Cocoa

struct AspectPreset {
    let name: String
    let ratio: CGFloat

    static let all: [AspectPreset] = [
        AspectPreset(name: "4:3", ratio: 4.0 / 3.0),
        AspectPreset(name: "16:9", ratio: 16.0 / 9.0),
        AspectPreset(name: "16:10", ratio: 16.0 / 10.0),
        AspectPreset(name: "3:4", ratio: 3.0 / 4.0),
        AspectPreset(name: "9:16", ratio: 9.0 / 16.0),
        AspectPreset(name: "10:16", ratio: 10.0 / 16.0),
    ]

    /// Index where portrait presets begin.
    static let portraitStart = 3

    /// Virtual display pixel size for this preset.
    /// Landscape: 1080 tall. Portrait: 1080 wide. Rounded to even numbers.
    var pixelSize: (width: Int, height: Int) {
        if ratio >= 1.0 {
            return (Int(round(1080 * ratio / 2.0)) * 2, 1080)
        } else {
            return (1080, Int(round(1080 / ratio / 2.0)) * 2)
        }
    }
}

/// Settings remembered between launches.
enum Preferences {
    private static var defaults: UserDefaults { .standard }

    static var presetIndex: Int {
        get { min(max(defaults.integer(forKey: "presetIndex"), 0), AspectPreset.all.count - 1) }
        set { defaults.set(newValue, forKey: "presetIndex") }
    }

    static var preset: AspectPreset { AspectPreset.all[presetIndex] }

    static var dimOpacity: CGFloat {
        get { defaults.object(forKey: "dimOpacity") == nil ? 0.35 : CGFloat(defaults.double(forKey: "dimOpacity")) }
        set { defaults.set(Double(newValue), forKey: "dimOpacity") }
    }

    /// Capture region as fractions of the screen (x, y, width, height), so it
    /// carries over between screens of different sizes.
    static func region(in bounds: NSRect) -> NSRect? {
        guard let v = defaults.array(forKey: "region") as? [Double], v.count == 4 else { return nil }
        return NSRect(x: v[0] * bounds.width, y: v[1] * bounds.height,
                      width: v[2] * bounds.width, height: v[3] * bounds.height)
    }

    static func saveRegion(_ r: NSRect, in bounds: NSRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        defaults.set([r.minX / bounds.width, r.minY / bounds.height,
                      r.width / bounds.width, r.height / bounds.height].map(Double.init),
                     forKey: "region")
    }
}
