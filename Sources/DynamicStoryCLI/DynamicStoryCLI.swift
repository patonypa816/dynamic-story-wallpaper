import Foundation

@main
struct DynamicStoryCLI {
    static func main() async {
        let args = Array(CommandLine.arguments.dropFirst())
        await CommandRouter.dispatch(arguments: args)
    }
}
