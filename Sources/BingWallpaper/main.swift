import Foundation
import BingWallpaperKit

// The library target owns all application logic; this shim only forwards the
// process arguments and the resulting exit code.
let exitCode = AppMain.entry(arguments: Array(CommandLine.arguments.dropFirst()))
exit(exitCode)
