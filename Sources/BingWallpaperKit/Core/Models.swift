import Foundation

// MARK: - Application identity

public enum AppInfo {
    public static let name = "Bing Wallpaper"
    public static let bundleIdentifier = "com.bingwallpaper.mac"
    public static let version = "1.0.0"
    /// Label of the LaunchAgent plist used to start the app when the user logs in.
    public static let launchAgentLabel = "com.bingwallpaper.mac.launchagent"
    /// Maximum number of downloaded wallpaper files kept in the cache directory.
    public static let wallpaperCacheLimit = 30
    /// How often the app asks Bing whether the image of the day changed.
    public static let defaultPollInterval: TimeInterval = 60 * 60
}

// MARK: - Bing image

/// One image of the day as advertised by Bing's `HPImageArchive` endpoint.
public struct BingImage: Equatable, Sendable {
    /// Absolute URL of the image that should be downloaded.
    public let url: URL
    /// Fallback URL (usually the archive provided 1920x1080 variant) used when
    /// `url` cannot be downloaded, e.g. because the requested resolution is not
    /// published for today's image.
    public let fallbackURL: URL?
    /// Bing's `urlbase`, e.g. `/th?id=OHR.LaplandTree_EN-US7910101091`.
    public let urlBase: String
    /// Copyright / credit line, e.g. "Snow-covered forest ..., Finland (© ...)".
    public let copyright: String
    /// Link that opens the Bing page about the image.
    public let copyrightLink: URL?
    /// Human readable image title, e.g. "Dance of the Northern Lights".
    public let title: String
    /// Bing's `startdate`, e.g. "20261208". Identifies the image of the day.
    public let startDate: String
    /// Bing's `enddate`, e.g. "20261209".
    public let endDate: String?

    public init(
        url: URL,
        fallbackURL: URL? = nil,
        urlBase: String,
        copyright: String,
        copyrightLink: URL?,
        title: String,
        startDate: String,
        endDate: String? = nil
    ) {
        self.url = url
        self.fallbackURL = fallbackURL
        self.urlBase = urlBase
        self.copyright = copyright
        self.copyrightLink = copyrightLink
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
    }

    /// Stable key for the day this image belongs to.
    public var dayKey: String { startDate }

    /// File-system friendly base name derived from the copyright line.
    public func suggestedFileName() -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let sanitized = copyright
            .components(separatedBy: invalid)
            .joined(separator: "_")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let base = sanitized.isEmpty ? "Bing Wallpaper" : sanitized
        return String(base.prefix(120))
    }
}

// MARK: - Resolution

/// Which flavour of Bing's source image should be downloaded.
public enum ImageResolution: String, Codable, CaseIterable, Sendable {
    /// Pick a resolution based on the connected displays.
    case auto
    /// 3840x2160 (Bing `_UHD` variant).
    case uhd
    /// 1920x1080 (Bing `_1920x1080` variant).
    case fullHD = "full-hd"

    public var displayName: String {
        switch self {
        case .auto: return "Automatic"
        case .uhd: return "4K UHD"
        case .fullHD: return "Full HD"
        }
    }

    /// Suffix appended to `urlbase` when the archive did not use this flavour already.
    public var urlSuffix: String? {
        switch self {
        case .auto: return nil
        case .uhd: return "_UHD"
        case .fullHD: return "_1920x1080"
        }
    }

    /// Resolve `.auto` against the widest display, in pixels.
    public static func resolve(_ requested: ImageResolution, screenPixelWidth: Int) -> ImageResolution {
        switch requested {
        case .auto: return screenPixelWidth >= 3200 ? .uhd : .fullHD
        case .uhd, .fullHD: return requested
        }
    }
}

// MARK: - Market

public enum BingMarket {
    public static let fallback = "en-US"

    /// Map the configured market value ("auto" means the user's locale) to a
    /// market code understood by Bing, e.g. "en-US" or "zh-CN".
    public static func resolve(_ configured: String, locale: Locale = .current) -> String {
        let trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty || trimmed.lowercased() == "auto" else { return trimmed }

        if let language = locale.language.languageCode?.identifier,
           let region = locale.region?.identifier,
           !language.isEmpty, !region.isEmpty {
            return "\(language)-\(region)"
        }
        if let language = locale.language.languageCode?.identifier, !language.isEmpty {
            return language
        }
        let identifier = locale.identifier.replacingOccurrences(of: "_", with: "-")
        return identifier.isEmpty ? fallback : identifier
    }
}

// MARK: - Errors

public enum BingError: Error, LocalizedError, Equatable {
    case invalidURL(String)
    case badStatus(Int)
    case malformedPayload(String)
    case noImages
    case emptyImageData
    case unexpectedContentType(String)
    case transport(String)
    case unsupportedImage(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let value): return "Invalid Bing URL: \(value)"
        case .badStatus(let code): return "Bing returned HTTP \(code)."
        case .malformedPayload(let why): return "Could not read Bing's response: \(why)"
        case .noImages: return "Bing did not return an image of the day."
        case .emptyImageData: return "Bing returned an empty image."
        case .unexpectedContentType(let type): return "Bing returned an unexpected content type: \(type)"
        case .transport(let why): return "Network error: \(why)"
        case .unsupportedImage(let why): return "Unsupported image data: \(why)"
        }
    }
}

// MARK: - Image data validation

public enum ImageDataValidator {
    /// JPEG files start with FF D8 FF. Bing always serves JPEG.
    public static func looksLikeJPEG(_ data: Data) -> Bool {
        guard data.count >= 3 else { return false }
        let prefix = [UInt8](data.prefix(3))
        return prefix == [0xFF, 0xD8, 0xFF]
    }

    /// A wallpaper smaller than this is almost certainly an error page.
    public static let minimumReasonableSize = 32 * 1024

    public static func isValidWallpaper(_ data: Data) -> Bool {
        looksLikeJPEG(data) && data.count >= minimumReasonableSize
    }
}

// MARK: - User settings

/// Persisted user settings. Decoding is tolerant so a settings file written by
/// an older version keeps working; `launchAtLogin` and `syncLockScreen` default
/// to `true`, mirroring the original Windows application.
public struct AppSettings: Codable, Equatable, Sendable {
    public var launchAtLogin: Bool
    public var syncLockScreen: Bool
    public var market: String
    public var resolution: ImageResolution

    // Last applied image (also used by the menu and the "Save Wallpaper" action).
    public var lastImageDayKey: String?
    public var lastImageURL: String?
    public var lastCopyright: String?
    public var lastCopyrightLink: String?
    public var lastImageTitle: String?
    public var lastUpdated: Date?
    public var lastSavedWallpaperPath: String?
    public var lastLockScreenOutcome: String?

    public init(
        launchAtLogin: Bool = true,
        syncLockScreen: Bool = true,
        market: String = "auto",
        resolution: ImageResolution = .auto,
        lastImageDayKey: String? = nil,
        lastImageURL: String? = nil,
        lastCopyright: String? = nil,
        lastCopyrightLink: String? = nil,
        lastImageTitle: String? = nil,
        lastUpdated: Date? = nil,
        lastSavedWallpaperPath: String? = nil,
        lastLockScreenOutcome: String? = nil
    ) {
        self.launchAtLogin = launchAtLogin
        self.syncLockScreen = syncLockScreen
        self.market = market
        self.resolution = resolution
        self.lastImageDayKey = lastImageDayKey
        self.lastImageURL = lastImageURL
        self.lastCopyright = lastCopyright
        self.lastCopyrightLink = lastCopyrightLink
        self.lastImageTitle = lastImageTitle
        self.lastUpdated = lastUpdated
        self.lastSavedWallpaperPath = lastSavedWallpaperPath
        self.lastLockScreenOutcome = lastLockScreenOutcome
    }

    private enum CodingKeys: String, CodingKey {
        case launchAtLogin, syncLockScreen, market, resolution
        case lastImageDayKey, lastImageURL, lastCopyright, lastCopyrightLink, lastImageTitle
        case lastUpdated, lastSavedWallpaperPath, lastLockScreenOutcome
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        launchAtLogin = try container.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? true
        syncLockScreen = try container.decodeIfPresent(Bool.self, forKey: .syncLockScreen) ?? true
        market = try container.decodeIfPresent(String.self, forKey: .market) ?? "auto"
        resolution = try container.decodeIfPresent(ImageResolution.self, forKey: .resolution) ?? .auto
        lastImageDayKey = try container.decodeIfPresent(String.self, forKey: .lastImageDayKey)
        lastImageURL = try container.decodeIfPresent(String.self, forKey: .lastImageURL)
        lastCopyright = try container.decodeIfPresent(String.self, forKey: .lastCopyright)
        lastCopyrightLink = try container.decodeIfPresent(String.self, forKey: .lastCopyrightLink)
        lastImageTitle = try container.decodeIfPresent(String.self, forKey: .lastImageTitle)
        lastUpdated = try container.decodeIfPresent(Date.self, forKey: .lastUpdated)
        lastSavedWallpaperPath = try container.decodeIfPresent(String.self, forKey: .lastSavedWallpaperPath)
        lastLockScreenOutcome = try container.decodeIfPresent(String.self, forKey: .lastLockScreenOutcome)
    }
}

// MARK: - Lock screen

public enum LockScreenSyncOutcome: Equatable, Sendable {
    /// macOS shows the desktop wallpaper on the lock screen, so the image is
    /// already in sync after the desktop wallpaper was applied.
    case mirroredBySystem(String)
    /// Syncing was disabled or not applicable; the reason is user presentable.
    case skipped(String)
    case failed(String)

    public var summary: String {
        switch self {
        case .mirroredBySystem(let detail): return detail
        case .skipped(let reason): return reason
        case .failed(let reason): return reason
        }
    }

    public var isSuccess: Bool {
        if case .failed = self { return false }
        return true
    }
}
