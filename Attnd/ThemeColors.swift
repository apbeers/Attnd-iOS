// ThemeColors.swift
// Attnd (app and App Clip)
//
// API-023 colour themes in the app: `event.theme` (light / dark × primary / secondary / tertiary,
// already contrast-adjusted by the server) becomes dynamic colours that follow the appearance.
//   - primary → the tint (TabView accent, glass prominent buttons, links), instead of
//     `accent_color`; without a theme (or a role) the tint stays `accent_color`, else the asset
//     AccentColor (brand purple). Text on a filled tint (prominent buttons, `onTintForeground()`)
//     is white or ink by the WCAG rule (`ThemeContrast.onColor`), per mode.
//   - secondary → soft surfaces: a light wash on cards (`blockCardBackground`), 14 % / 24 % of it
//     over the surface (`ThemeContrast.softWash`, the server's `--color-brand-soft`).
//   - tertiary → highlights: progress bars.
// Screenshot mode keeps the brand purple (no theme, no accent).

import SwiftUI
import UIKit

enum ThemePalette {
    /// A colour that is `light` in light mode and `dark` in dark mode; a missing side uses
    /// `fallback` (nil everywhere → nil).
    static func dynamic(light: String?, dark: String?, fallback: String? = nil,
                        lightAlpha: Double = 1, darkAlpha: Double = 1) -> Color? {
        let lightHex = light ?? fallback
        let darkHex = dark ?? fallback
        guard let lightColor = (uiColor(lightHex) ?? uiColor(darkHex))?.withAlphaComponent(lightAlpha),
              let darkColor = (uiColor(darkHex) ?? uiColor(lightHex))?.withAlphaComponent(darkAlpha) else { return nil }
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? darkColor : lightColor
        })
    }

    static func uiColor(_ hex: String?) -> UIColor? {
        HexColor.components(hex).map { UIColor(red: $0.red, green: $0.green, blue: $0.blue, alpha: 1) }
    }

    /// The asset AccentColor's light / dark values (the brand purple).
    static let brandLight = "#431F86"
    static let brandDark = "#9D7BEA"
}

extension AppState {
    /// The event's theme for the apps (API-023), never in screenshot mode.
    var eventTheme: EventTheme? {
        ScreenshotMode.isActive ? nil : currentEvent?.theme
    }

    /// The tint: the theme's primary, else `accent_color`; nil = the asset AccentColor.
    var tintColor: Color? {
        guard !ScreenshotMode.isActive else { return nil }
        let accent = accentHex
        guard let theme = eventTheme else { return ThemePalette.dynamic(light: accent, dark: accent) }
        return ThemePalette.dynamic(light: theme.hex(\.primary, dark: false), dark: theme.hex(\.primary, dark: true), fallback: accent)
    }

    /// The tint's hex per mode, with the same fallbacks as `tintColor` (the brand when nothing is valid).
    var tintHexes: (light: String, dark: String) {
        let accent = ScreenshotMode.isActive ? nil : accentHex
        let theme = eventTheme
        let light = [theme?.hex(\.primary, dark: false), accent, theme?.hex(\.primary, dark: true)]
            .compactMap { $0 }.first { HexColor.components($0) != nil }
        let dark = [theme?.hex(\.primary, dark: true), accent, theme?.hex(\.primary, dark: false)]
            .compactMap { $0 }.first { HexColor.components($0) != nil }
        if light == nil && dark == nil { return (ThemePalette.brandLight, ThemePalette.brandDark) }
        return (light ?? dark ?? ThemePalette.brandLight, dark ?? light ?? ThemePalette.brandDark)
    }

    /// Text on the filled tint, white or ink per mode (the WCAG rule, `ThemeContrast.onColor`).
    var onTintColor: Color {
        let hexes = tintHexes
        return ThemePalette.dynamic(light: ThemeContrast.onColor(hexes.light), dark: ThemeContrast.onColor(hexes.dark)) ?? .white
    }

    /// Soft surfaces (the theme's secondary) as the card wash, already at its strength
    /// (`ThemeContrast.softWash`: 14 % light, 24 % dark); nil without a theme.
    var themeSoftColor: Color? {
        eventTheme.flatMap {
            ThemePalette.dynamic(light: $0.hex(\.secondary, dark: false), dark: $0.hex(\.secondary, dark: true),
                                 lightAlpha: ThemeContrast.softWash(dark: false), darkAlpha: ThemeContrast.softWash(dark: true))
        }
    }

    /// Highlights (the theme's tertiary), nil without a theme.
    var themeHighlightColor: Color? {
        eventTheme.flatMap { ThemePalette.dynamic(light: $0.hex(\.tertiary, dark: false), dark: $0.hex(\.tertiary, dark: true)) }
    }

    /// The Live Activity's accent: the theme's light primary, else `accent_color`.
    var liveActivityAccentHex: String? {
        eventTheme?.hex(\.primary, dark: false) ?? accentHex
    }

    /// The Live Activity's full theme (API-023): nil without a theme (the server sends none
    /// when the organizer switched it off for the apps) → `liveActivityAccentHex` alone.
    var liveActivityTheme: EventActivityAttributes.ActivityTheme? {
        LiveThemeMapping.activityTheme(eventTheme)
    }
}

extension EnvironmentValues {
    /// API-023 secondary (soft surfaces) as the card wash, alpha included; set at the top of the event UI.
    @Entry var themeSoft: Color? = nil
    /// Text on the filled tint (white or ink, the WCAG rule); nil = the system's label colour.
    @Entry var onTint: Color? = nil
    /// API-023 tertiary (highlights).
    @Entry var themeHighlight: Color? = nil
}

extension View {
    /// The tint and theme colours of the joined event, for the tab view and its sheets.
    func eventTheme(_ appState: AppState) -> some View {
        self
            .tint(appState.tintColor ?? Color.accentColor)
            .environment(\.themeSoft, appState.themeSoftColor)
            .environment(\.themeHighlight, appState.themeHighlightColor)
            .environment(\.onTint, appState.onTintColor)
    }

    /// Text and symbols on a filled tint (prominent buttons, tinted badges) in the WCAG on-colour;
    /// outside the event UI (no `onTint`) `fallback`, else the system's own label colour.
    func onTintForeground(fallback: Color? = nil) -> some View {
        modifier(OnTintForeground(fallback: fallback))
    }
}

private struct OnTintForeground: ViewModifier {
    let fallback: Color?
    @Environment(\.onTint) private var onTint

    func body(content: Content) -> some View {
        if let color = onTint ?? fallback {
            content.foregroundStyle(color)
        } else {
            content
        }
    }
}

