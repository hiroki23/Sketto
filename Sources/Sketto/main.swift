import AppKit

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.setActivationPolicy(delegate.initialPolicy)
    application.delegate = delegate
    withExtendedLifetime(delegate) { application.run() }
}
