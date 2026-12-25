import AppKit

// Scripts call the executable directly. Finder and `open` never pass these commands.
let arguments = Array(CommandLine.arguments.dropFirst())
if let command = arguments.first, CommandLineTool.commands.contains(command) {
    exit(CommandLineTool.run(arguments))
}
if arguments.first == UpdateRecovery.command {
    exit(UpdateRecovery.run(Array(arguments.dropFirst())))
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.setActivationPolicy(delegate.initialPolicy)
    application.delegate = delegate
    withExtendedLifetime(delegate) { application.run() }
}
