// ThemeContrast.swift
// Attnd (app and App Clip)
//
// API-023 theme maths (pure, also run in the Linux harness; Android `ThemeContrast` in `Theme.kt`, the server's
// `events/theme.py`): the WCAG on-colour for text on a filled colour (white when it reaches 4.5:1, else the ink
// #120F22 when that does, else whichever contrasts more), and the soft card wash's strength (the server's
// `--color-brand-soft`: 14 % of the secondary over the surface in light mode, 24 % in dark).

import Foundation

enum ThemeContrast {
    static let white = "#FFFFFF"
    /// The server's darkest text: text on light fills.
    static let ink = "#120F22"
    /// WCAG AA for normal text.
    static let textMin = 4.5

    /// The secondary's share in the soft card wash (`--color-brand-soft`).
    static func softWash(dark: Bool) -> Double { dark ? 0.24 : 0.14 }

    /// WCAG 2.2 relative luminance (sRGB) of "#RRGGBB"; nil for anything else.
    static func luminance(_ hex: String?) -> Double? {
        guard let c = HexColor.components(hex) else { return nil }
        func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.red) + 0.7152 * lin(c.green) + 0.0722 * lin(c.blue)
    }

    /// WCAG contrast ratio, 1 … 21; nil when either colour isn't "#RRGGBB".
    static func contrast(_ a: String?, _ b: String?) -> Double? {
        guard let la = luminance(a), let lb = luminance(b) else { return nil }
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// Text on a filled `fill` (the server's `--color-on-brand` rule); nil for an invalid colour.
    static func onColor(_ fill: String?) -> String? {
        guard let onWhite = contrast(fill, white), let onInk = contrast(fill, ink) else { return nil }
        if onWhite >= textMin { return white }
        if onInk >= textMin { return ink }
        return onWhite >= onInk ? white : ink
    }
}
