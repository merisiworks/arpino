import AppKit
import ArpinoMac

@main
enum ArpinoMain {
    @MainActor
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        // The program begins again without the link.
        if let program = CommandLineTool.programBehindALink() { become(program, arguments) }
        if let output = CommandLineTool.output(for: arguments) { exit(output.write()) }
        if let app = CommandLineTool.appToOpen() { become("/usr/bin/open", [app, "--args"] + arguments) }
        let application = ArpinoApplication.shared
        // A second copy would install a second keyboard tap. Hand over to the running one before anything else is
        // created or asked for.
        if MacSingleInstanceGuard.yieldToRunningCopy() { return }
        let delegate = AppDelegate()
        application.delegate = delegate
        (application as? ArpinoApplication)?.menuTakesKey = { delegate.menus.takesKey($0) }
        application.setActivationPolicy(.accessory)
        // The application does not keep its delegate alive.
        withExtendedLifetime(delegate) { application.run() }
    }

    /// This process goes on as another program. If that is not possible, it stays what it is.
    private static func become(_ program: String, _ arguments: [String]) {
        var words = ([program] + arguments).map { strdup($0) }
        words.append(nil)
        execv(program, words)
    }
}
