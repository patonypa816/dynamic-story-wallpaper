import DynamicStoryCore
import Foundation

@main
struct DynamicStoryCLI {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.contains("--version") || args.contains("-v") {
            print("dsw \(DynamicStoryCore.version) (schema v\(DynamicStoryCore.supportedRecipeSchemaVersion))")
            return
        }

        print("""
        dsw \(DynamicStoryCore.version) — Dynamic Story Wallpaper CLI

        Usage:
          dsw --version      Show CLI and core schema version
          dsw --help         Show this help message

        Subcommands (validate / generate / pack) will be added in Phase 1.
        """)
    }
}
