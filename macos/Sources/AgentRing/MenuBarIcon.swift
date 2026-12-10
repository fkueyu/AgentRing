// MenuBarIcon.swift — the brand ring as a template image for the menu bar.
//
// The PNGs are generated from macos/Resources/Logo.png by build.sh. A template
// image lets AppKit invert the artwork automatically for light/dark menu bars.

import AppKit

enum MenuBarIcon {
    static let image: NSImage? = {
        let bundle = Bundle.main
        // Prefer the 2x asset for Retina, but always expose an 18 pt image.
        // build.sh copies the two PNGs; Xcode combines the same names into a
        // single TIFF, so accept either packaged form.
        let path = bundle.path(forResource: "MenuBarIcon@2x", ofType: "png")
            ?? bundle.path(forResource: "MenuBarIcon", ofType: "png")
            ?? bundle.path(forResource: "MenuBarIcon", ofType: "tiff")
        guard let path, let image = NSImage(contentsOfFile: path) else { return nil }
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }()

    /// The menu-bar item is one template image, not an HStack of image and
    /// text: SwiftUI pads a multi-view label on both sides, which made the
    /// status item noticeably wider than every other app's icon.
    static func statusImage(active: Int, waiting: Int, errors: Int) -> NSImage? {
        guard let ring = image else { return nil }
        let height: CGFloat = 18
        var parts: [NSImage] = [ring]

        if waiting > 0, let mark = symbol("hand.raised.fill") {
            parts.append(mark)
        } else if errors > 0, let mark = symbol("exclamationmark.triangle.fill") {
            parts.append(mark)
        }
        if active > 0, let count = countImage(active) {
            parts.append(count)
        }

        guard parts.count > 1 else { return ring }

        let gap: CGFloat = 2
        let width = parts.reduce(0) { $0 + $1.size.width } + gap * CGFloat(parts.count - 1)
        let composed = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            var x: CGFloat = 0
            for part in parts {
                let y = (height - part.size.height) / 2
                part.draw(in: NSRect(x: x, y: y, width: part.size.width, height: part.size.height))
                x += part.size.width + gap
            }
            return true
        }
        composed.isTemplate = true
        return composed
    }

    private static func symbol(_ name: String) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config) else { return nil }
        image.size = NSSize(width: 13, height: 13)
        image.isTemplate = true
        return image
    }

    private static func countImage(_ count: Int) -> NSImage? {
        let text = NSAttributedString(
            string: "\(count)",
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold),
                .foregroundColor: NSColor.black,
            ]
        )
        let size = text.size()
        let image = NSImage(
            size: NSSize(width: ceil(size.width), height: 18),
            flipped: false
        ) { _ in
            text.draw(at: NSPoint(x: 0, y: (18 - size.height) / 2))
            return true
        }
        image.isTemplate = true
        return image
    }
}
