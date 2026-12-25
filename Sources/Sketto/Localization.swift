import Foundation

extension Bundle {
    // The signed app keeps localizations at its root so macOS can discover
    // its languages, permission messages, document names, and Services menu.
    static let sketto: Bundle = {
        if Bundle.main.bundleURL.pathExtension == "app" { return .main }

        // A command run through a link in PATH doesn't find its own app bundle.
        if let program = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            let app = program.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            if app.pathExtension == "app", let bundle = Bundle(url: app) { return bundle }
        }

        // SwiftPM runs tests and the preview generator outside an app bundle.
        let resources = Bundle.module
        if let language = ProcessInfo.processInfo.environment["SKETTO_PREVIEW_LANGUAGE"],
           let path = resources.url(forResource: language, withExtension: "lproj"),
           let localized = Bundle(url: path) {
            return localized
        }
        return resources
    }()
}
