import AppKit
import Observation
import os
import PhoneLinkEngine

private let logger = AppLog(category: "wallpaper")

/// The selected phone's wallpaper, for the sidebar: its picture of the phone and, while the user
/// keeps "Use phone wallpaper as background" on, its background.
@MainActor
@Observable
public final class WallpaperModel {
    /// The phone's wallpaper; `nil` when there is none (or it does not decode).
    public private(set) var image: NSImage?

    /// The user's setting (default on), kept in the app's preferences.
    public var usesAsBackground: Bool {
        didSet { defaults.set(usesAsBackground, forKey: PreferenceKeys.useWallpaperAsBackground) }
    }

    /// The background shows: the setting is on, macOS's Reduce Transparency is off, and there is a
    /// wallpaper.
    public var showsBackground: Bool {
        usesAsBackground && !transparencyReduced && image != nil
    }

    /// macOS's Reduce Transparency, re-read when the accessibility display options change.
    public private(set) var transparencyReduced: Bool

    private let api: any WallpaperApiProtocol
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let reducesTransparency: @MainActor () -> Bool
    @ObservationIgnored private var accessibilityObserver: NSObjectProtocol?

    public convenience init(api: any WallpaperApiProtocol, hub: EngineEventHub) {
        self.init(
            api: api,
            hub: hub,
            defaults: .standard,
            reducesTransparency: { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }
        )

        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.accessibilityChanged() }
        }
    }

    init(
        api: any WallpaperApiProtocol,
        hub: EngineEventHub,
        defaults: UserDefaults,
        reducesTransparency: @escaping @MainActor () -> Bool
    ) {
        self.api = api
        self.defaults = defaults
        self.reducesTransparency = reducesTransparency
        transparencyReduced = reducesTransparency()
        usesAsBackground = defaults.object(forKey: PreferenceKeys.useWallpaperAsBackground) as? Bool ?? true

        hub.onEvent { [weak self] event in
            self?.handle(event)
        }
        hub.onStart { [weak self] in
            self?.reload()
        }
    }

    /// Re-reads Reduce Transparency.
    public func accessibilityChanged() {
        transparencyReduced = reducesTransparency()
    }

    public func reload() {
        do {
            guard let wallpaper = try api.wallpaper() else {
                logger.info("no phone wallpaper to show")
                image = nil
                return
            }
            let hint = Self.formatHint(of: wallpaper.image)
            logger.info("phone wallpaper received: \(wallpaper.image.count) bytes (\(hint, privacy: .public))")
            image = NSImage(data: wallpaper.image)
            if image == nil {
                logger.notice("phone wallpaper not decoded (\(wallpaper.image.count) bytes, \(hint, privacy: .public)); the sidebar shows none")
            }
        } catch let error as FeatureApiError where error == .NotStarted || error == .NoPhone {
            image = nil
        } catch {
            logger.error("phone wallpaper not read: \(error: error)")
        }
    }

    /// The kind of wallpaper data, from its magic bytes — for diagnosing what a phone sends (a live
    /// wallpaper's fallback default, say, or bytes that do not decode).
    static func formatHint(of data: Data) -> String {
        guard data.count >= 12 else { return "\(data.count) bytes" }
        let bytes = [UInt8](data.prefix(12))
        if bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF { return "jpeg" }
        if bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47 { return "png" }
        if bytes[0] == 0x47, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x38 { return "gif" }
        if bytes[0] == 0x42, bytes[1] == 0x4D { return "bmp" }
        if bytes[0] == 0x52, bytes[1] == 0x49, bytes[2] == 0x46, bytes[3] == 0x46,
           bytes[8] == 0x57, bytes[9] == 0x45, bytes[10] == 0x42, bytes[11] == 0x50 {
            return "webp"
        }
        if bytes[4] == 0x66, bytes[5] == 0x74, bytes[6] == 0x79, bytes[7] == 0x70 {
            let brand = String(data: data[8..<12], encoding: .ascii) ?? "?"
            switch brand {
            case "heic", "heix", "heif", "mif1", "msf1": return "heic/heif (\(brand))"
            case "isom", "iso2", "mp42", "avc1", "qt  ": return "mp4 video (\(brand))"
            default: return "iso media (\(brand))"
            }
        }
        if bytes[0] == 0x1A, bytes[1] == 0x45, bytes[2] == 0xDF, bytes[3] == 0xA3 {
            return "webm/mkv video"
        }
        return "unknown"
    }

    private func handle(_ event: EngineEvent) {
        switch event {
        case .wallpaper(.changed), .resync(feature: .wallpaper), .phoneChanged, .phoneUnlinked, .accountRemoved:
            reload()
        default:
            break
        }
    }
}
