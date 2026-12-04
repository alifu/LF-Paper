//
//  AppSettings.swift
//  LF-Paper
//

import AppKit

/// Settings keys, defaults and limits. Views read and write them with `@AppStorage`.
nonisolated enum AppSettings {
    enum Key {
        static let appearance = "settings.appearance"
        static let editorFontSize = "settings.editorFontSize"
        static let jsonIndentation = "settings.jsonIndentation"
        static let autosaves = "settings.autosaves"
        static let unsavedChangesOnClose = "settings.unsavedChangesOnClose"
        static let wrapsLines = "settings.wrapsLines"
        static let editorTheme = "settings.editorTheme"
        static let customTheme = "settings.customTheme"
        static let largeFileThresholdMB = "settings.largeFileThresholdMB"
    }

    enum Zoom {
        case bigger
        case smaller
        case actualSize
    }

    static let defaultFontSize = 13.0
    /// Rainglow's GitHub, until someone picks another theme.
    static let defaultEditorTheme = EditorThemeSetting.github
    /// Long lines run past the edge and scroll sideways, as in code editors. The scratchpad always wraps.
    static let defaultWrapsLines = false
    static let fontSizeRange: ClosedRange<Double> = 9...32
    static let fontSizeStep = 1.0
    /// How long after typing stops an autosave happens.
    static let autosaveDelay: Duration = .seconds(1)

    /// JSON files bigger than this (in MB) open read-only in the large-file viewer, not the editor.
    static let defaultLargeFileThresholdMB = 100
    static let largeFileThresholdRange: ClosedRange<Int> = 10...4_096
    private static let bytesPerMegabyte = 1 << 20

    /// The large-file threshold in bytes, from Settings.
    static func largeFileThreshold(in defaults: UserDefaults = .standard) -> Int {
        let stored = defaults.object(forKey: Key.largeFileThresholdMB) as? Int ?? defaultLargeFileThresholdMB
        let megabytes = min(max(stored, largeFileThresholdRange.lowerBound), largeFileThresholdRange.upperBound)
        return megabytes * bytesPerMegabyte
    }

    static func clampedFontSize(_ size: Double) -> Double {
        min(max(size, fontSizeRange.lowerBound), fontSizeRange.upperBound)
    }

    /// The font size after View › Bigger, Smaller or Actual Size.
    static func fontSize(_ size: Double, zoomed zoom: Zoom) -> Double {
        switch zoom {
        case .bigger: clampedFontSize(size + fontSizeStep)
        case .smaller: clampedFontSize(size - fontSizeStep)
        case .actualSize: defaultFontSize
        }
    }
}

/// Light, dark, or following the system.
nonisolated enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: Self { self }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// `nil` follows the system setting.
    var appearanceName: NSAppearance.Name? {
        switch self {
        case .system: nil
        case .light: .aqua
        case .dark: .darkAqua
        }
    }
}

/// How Format indents JSON.
nonisolated enum JSONIndentationSetting: String, CaseIterable, Identifiable {
    case twoSpaces
    case fourSpaces
    case tab

    var id: Self { self }

    var title: String {
        switch self {
        case .twoSpaces: "2 Spaces"
        case .fourSpaces: "4 Spaces"
        case .tab: "Tab"
        }
    }

    var indentation: JSONFormatter.Indentation {
        switch self {
        case .twoSpaces: .spaces(2)
        case .fourSpaces: .spaces(4)
        case .tab: .tab
        }
    }
}

/// What closing a window with unsaved changes does.
nonisolated enum UnsavedChangesOnClose: String, CaseIterable, Identifiable {
    case ask
    case saveAutomatically

    var id: Self { self }

    var title: String {
        switch self {
        case .ask: "Ask"
        case .saveAutomatically: "Save Automatically"
        }
    }

    /// The current setting; asking is the default.
    static func current(in defaults: UserDefaults = .standard) -> UnsavedChangesOnClose {
        defaults.string(forKey: AppSettings.Key.unsavedChangesOnClose).flatMap(Self.init(rawValue:)) ?? .ask
    }
}
