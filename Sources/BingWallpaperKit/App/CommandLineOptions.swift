import Foundation

public struct SelfTestOptions: Equatable {
    public var market: String?
    public var resolution: ImageResolution?
    public var applyWallpaper: Bool
    public var supportDirectory: URL?

    public init(market: String? = nil, resolution: ImageResolution? = nil, applyWallpaper: Bool = false, supportDirectory: URL? = nil) {
        self.market = market
        self.resolution = resolution
        self.applyWallpaper = applyWallpaper
        self.supportDirectory = supportDirectory
    }
}

public enum CommandLineCommand: Equatable {
    case gui(hidden: Bool, supportDirectory: URL?)
    case help
    case version
    case selfTest(SelfTestOptions)
    case printWallpaper
    case applyWallpaperFile(String)
    case printSettings(supportDirectory: URL?)
    case setLaunchAtLogin(Bool, supportDirectory: URL?)
    case setMarket(String, supportDirectory: URL?)
    case setResolution(ImageResolution, supportDirectory: URL?)
    case dumpMenu(supportDirectory: URL?)
    case dumpStatusMenu(supportDirectory: URL?)
}

public enum CommandLineError: Error, LocalizedError, Equatable {
    case unknownOption(String)
    case missingValue(String)
    case invalidValue(String, String)

    public var errorDescription: String? {
        switch self {
        case .unknownOption(let option): return "Unknown option: \(option)"
        case .missingValue(let option): return "Missing value for \(option)"
        case .invalidValue(let option, let value): return "Invalid value for \(option): \(value)"
        }
    }
}

public enum CommandLineOptions {
    public static let helpText = """
    \(AppInfo.name) \(AppInfo.version) — Bing's image of the day as your macOS wallpaper.

    Usage:
      BingWallpaper [options]

    Options:
      --self-test              Download today's image and report the result as JSON.
      --apply                  With --self-test: also apply the image as the wallpaper.
      --market <code>          Bing market, e.g. en-US, zh-CN, or auto (default: auto).
      --resolution <kind>      auto | uhd | full-hd (default: auto).
      --support-dir <path>     Override the Application Support directory (tests).
      --print-wallpaper        Print the current desktop picture paths as JSON.
      --apply-wallpaper <file> Apply the given image file to every display.
      --print-settings         Print the persisted settings as JSON.
      --set-launch-at-login <true|false>
                               Enable or disable the login LaunchAgent.
      --set-market <code>      Persist the Bing market (e.g. en-US, zh-CN, auto).
      --set-resolution <kind>  Persist auto | uhd | full-hd.
      --dump-menu              Print the menu bar menu contents as text (no GUI).
      --dump-status-menu       Dump the real NSMenu built by the menu bar controller.
      --hidden                 Start without opening any window (default for login).
      -h, --help               Show this help.
      -v, --version            Show the version.

    The GUI starts when no command is given. Run `scripts/build_app.sh` to build
    the .app bundle, or `scripts/run.sh` to build and launch it.
    """

    public static func parse(_ arguments: [String]) throws -> CommandLineCommand {
        var args = arguments
        var hidden = false
        var mode: CommandLineCommand = .gui(hidden: false, supportDirectory: nil)
        var modeWasSet = false
        var supportDirectory: URL?
        var selfTest = SelfTestOptions()

        func takeValue(_ option: String) throws -> String {
            guard !args.isEmpty else { throw CommandLineError.missingValue(option) }
            return args.removeFirst()
        }

        func setMode(_ command: CommandLineCommand) {
            mode = command
            modeWasSet = true
        }

        while !args.isEmpty {
            let argument = args.removeFirst()
            switch argument {
            case "-h", "--help":
                setMode(.help)
            case "-v", "--version":
                setMode(.version)
            case "--hidden":
                hidden = true
            case "--self-test":
                setMode(.selfTest(selfTest))
            case "--apply":
                selfTest.applyWallpaper = true
                if modeWasSet { setMode(.selfTest(selfTest)) }
            case "--market":
                selfTest.market = try takeValue(argument)
            case "--resolution":
                let raw = try takeValue(argument)
                guard let resolution = ImageResolution(rawValue: raw) else {
                    throw CommandLineError.invalidValue(argument, raw)
                }
                selfTest.resolution = resolution
            case "--support-dir":
                supportDirectory = URL(fileURLWithPath: try takeValue(argument))
                selfTest.supportDirectory = supportDirectory
            case "--print-wallpaper":
                setMode(.printWallpaper)
            case "--apply-wallpaper":
                setMode(.applyWallpaperFile(try takeValue(argument)))
            case "--print-settings":
                setMode(.printSettings(supportDirectory: nil))
            case "--set-launch-at-login":
                let raw = try takeValue(argument).lowercased()
                let enabled: Bool
                switch raw {
                case "true", "1", "yes", "on": enabled = true
                case "false", "0", "no", "off": enabled = false
                default: throw CommandLineError.invalidValue(argument, raw)
                }
                setMode(.setLaunchAtLogin(enabled, supportDirectory: nil))
            case "--set-market":
                let raw = try takeValue(argument)
                guard !raw.isEmpty else { throw CommandLineError.invalidValue(argument, raw) }
                setMode(.setMarket(raw, supportDirectory: nil))
            case "--set-resolution":
                let raw = try takeValue(argument)
                guard let resolution = ImageResolution(rawValue: raw) else {
                    throw CommandLineError.invalidValue(argument, raw)
                }
                setMode(.setResolution(resolution, supportDirectory: nil))
            case "--dump-menu":
                setMode(.dumpMenu(supportDirectory: nil))
            case "--dump-status-menu":
                setMode(.dumpStatusMenu(supportDirectory: nil))
            default:
                throw CommandLineError.unknownOption(argument)
            }
        }

        // Thread the support directory through commands that need it.
        switch mode {
        case .gui(_, _):
            return .gui(hidden: hidden, supportDirectory: supportDirectory)
        case .selfTest:
            selfTest.supportDirectory = supportDirectory
            return .selfTest(selfTest)
        case .printSettings:
            return .printSettings(supportDirectory: supportDirectory)
        case .setLaunchAtLogin(let enabled, _):
            return .setLaunchAtLogin(enabled, supportDirectory: supportDirectory)
        case .setMarket(let code, _):
            return .setMarket(code, supportDirectory: supportDirectory)
        case .setResolution(let resolution, _):
            return .setResolution(resolution, supportDirectory: supportDirectory)
        case .dumpMenu:
            return .dumpMenu(supportDirectory: supportDirectory)
        case .dumpStatusMenu:
            return .dumpStatusMenu(supportDirectory: supportDirectory)
        case .help, .version, .printWallpaper, .applyWallpaperFile:
            return mode
        }
    }
}
