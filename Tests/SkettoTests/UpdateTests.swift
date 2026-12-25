import Foundation
import Security
import Testing
@testable import Sketto

@Test func versionsCompareNumerically() {
    #expect(Release.isNewer("0.10.0", than: "0.9.9"))
    #expect(Release.isNewer("1.0", than: "0.9.9"))
    #expect(Release.isNewer("0.2.1.1", than: "0.2.1"))
    #expect(!Release.isNewer("0.2.1", than: "0.2.1") && !Release.isNewer("0.2", than: "0.2.0"))
    #expect(!Release.isNewer("0.2.0", than: "0.2.1") && !Release.isNewer("2-beta", than: "1") && !Release.isNewer("", than: "0"))
}

@Test func releasesOnlyAcceptArchivesFromThisRepository() throws {
    func parse(_ page: String, _ asset: String) throws -> Release {
        try Release(github: Data("""
        {"tag_name": "v0.3.0", "html_url": "\(page)", "body": "Notes", "assets": [{"name": "a", "browser_download_url": "\(asset)"}]}
        """.utf8))
    }
    let base = Release.repository, good = base + "/releases/download/v0.3.0/Sketto-0.3.0-arm64.zip"
    #expect(try parse(base + "/releases/tag/v0.3.0", good).archive?.absoluteString == good)
    #expect(try parse(base + "/releases/tag/v0.3.0", "https://example.com/Sketto-0.3.0-arm64.zip").archive == nil)
    #expect(try parse(base + "/releases/tag/v0.3.0", base + "/releases/download/v0.2.0/Sketto-0.3.0-arm64.zip").archive == nil)
    #expect(throws: (any Error).self) { try parse("https://example.com/", good) }
}

@Test func onlyFixedIdentitiesInWritableFoldersUpdateThemselves() {
    func detect(_ path: String, stable: Bool = true, writable: Bool = true) -> Installation {
        Installation.detect(URL(fileURLWithPath: path), stable: stable, writable: { _ in writable })
    }
    // The real path may be a link on a developer's Mac.
    #expect(detect("/Applications/SkettoExample.app") == .direct)
    #expect(detect("/Applications/SkettoExample.app", stable: false) == .manual)
    #expect(detect("/Applications/SkettoExample.app", writable: false) == .manual)
    #expect(detect("/Volumes/Sketto/Sketto.app") == .manual)
    #expect(detect("/private/var/folders/x/AppTranslocation/1/d/Sketto.app") == .manual)
}

private struct Bundles {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("SkettoUpdate-" + UUID().uuidString)
    func tool(_ path: String, _ arguments: String...) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = arguments
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        try #require(p.terminationStatus == 0)
    }
    /// An explicit requirement stands in for a certificate, so tests never touch a keychain.
    func app(_ folder: String, _ version: String, _ build: Int, identity: String = "same developer", id: String = "test.sketto") throws -> URL {
        let app = root.appendingPathComponent(folder + "/Sketto.app"), contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/usr/bin/true", toPath: contents.appendingPathComponent("MacOS/Sketto").path)
        let info: NSDictionary = ["CFBundleIdentifier": id, "CFBundleExecutable": "Sketto", "CFBundlePackageType": "APPL",
                                  "CFBundleShortVersionString": version, "CFBundleVersion": String(build), "Signer": identity]
        try info.write(to: contents.appendingPathComponent("Info.plist"))
        try tool("/usr/bin/codesign", "--force", "--sign", "-", app.path)
        return app
    }
    func requirement() throws -> SecRequirement {
        var r: SecRequirement?
        try #require(SecRequirementCreateWithString("info[Signer] = \"same developer\"" as CFString, [], &r) == errSecSuccess)
        return try #require(r)
    }
    func open(_ app: URL, version: String = "2.0", build: Int = 1) throws -> UpdatePackage {
        let work = try UpdateRecovery.makeFolder(for: root), zip = root.appendingPathComponent(UUID().uuidString + ".zip")
        try tool("/usr/bin/ditto", "-c", "-k", "--keepParent", app.path, zip.path)
        return try UpdatePackage(archive: zip, folder: work, requirement: requirement(), identifier: "test.sketto", version: version, currentBuild: build)
    }
}

@Test func updateReplacesTheAppOnlyAfterVerification() throws {
    let b = Bundles()
    defer { try? FileManager.default.removeItem(at: b.root) }
    let current = try b.app("current", "1.0", 1), next = try b.app("next", "2.0", 2)
    func installed() -> String? {
        NSDictionary(contentsOf: current.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }
    #expect(throws: UpdatePackage.Problem.signature) { try b.open(b.app("other", "2.0", 2, identity: "stranger")) }
    #expect(throws: UpdatePackage.Problem.contents) { try b.open(b.app("renamed", "2.0", 2, id: "test.other")) }
    #expect(throws: UpdatePackage.Problem.contents) { try b.open(next, version: "3.0") }
    #expect(throws: UpdatePackage.Problem.contents) { try b.open(next, build: 2) }

    // Tampering between download and quitting leaves the current app in place.
    let tampered = try b.open(next)
    try Data("changed".utf8).write(to: tampered.app.appendingPathComponent("Contents/MacOS/Sketto"))
    #expect(throws: UpdatePackage.Problem.signature) { _ = try tampered.install(over: current) }
    #expect(installed() == "1.0")

    // Another copy of Sketto took this place while the update waited.
    let stale = try b.open(next)
    let newer = try b.app("newer", "3.0", 3)
    #expect(throws: UpdatePackage.Problem.changed) { _ = try stale.install(over: newer) }

    let good = try b.open(next)
    let previous = try good.install(over: current)
    #expect(NSDictionary(contentsOf: previous.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String == "1.0")
    #expect(installed() == "2.0")
    #expect(CodeIdentity.satisfies(try b.requirement(), current))
    #expect(CodeIdentity.stable(of: current) == nil)   // ad hoc signatures never count as fixed
    good.discard()
    #expect(!FileManager.default.fileExists(atPath: good.folder.path))
}

@Test func undoingAnUpdateNeverDropsASoundVersion() throws {
    let b = Bundles()
    defer { try? FileManager.default.removeItem(at: b.root) }
    func version(_ app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }
    func damage(_ app: URL) throws { try Data("changed".utf8).write(to: app.appendingPathComponent("Contents/MacOS/Sketto")) }
    func updated(_ name: String) throws -> (UpdatePackage, URL) {
        let current = try b.app(name, "1.0", 1), package = try b.open(b.app(name + "-next", "2.0", 2))
        _ = try package.install(over: current)
        return (package, current)
    }
    let (sound, first) = try updated("sound")
    #expect(throws: UpdatePackage.Problem.replace) { try sound.undo(over: first) }
    #expect(version(first) == "1.0")

    // A damaged new version still gives way to the previous one.
    let (broken, second) = try updated("broken")
    try damage(second)
    #expect(throws: UpdatePackage.Problem.replace) { try broken.undo(over: second) }
    #expect(version(second) == "1.0")
    #expect(CodeIdentity.satisfies(try b.requirement(), second))

    // Leave a copy alone that someone placed there in the meantime.
    let (late, replaced) = try updated("late")
    let other = try b.app("other", "3.0", 3)
    try FileManager.default.removeItem(at: replaced)
    try FileManager.default.moveItem(at: other, to: replaced)
    #expect(throws: UpdatePackage.Problem.changed) { try late.undo(over: replaced) }
    #expect(version(replaced) == "3.0" && version(late.app) == "1.0")

    let (kept, third) = try updated("kept")
    try damage(kept.app)
    try kept.undo(over: third)
    #expect(version(third) == "2.0")
    try damage(third)
    #expect(throws: UpdatePackage.Problem.stranded) { try kept.undo(over: third) }
}

@Test func archivesWithLinksOrExtraFilesAreRefused() throws {
    let b = Bundles()
    defer { try? FileManager.default.removeItem(at: b.root) }
    let linked = try b.app("linked", "2.0", 2)
    try FileManager.default.createSymbolicLink(atPath: linked.appendingPathComponent("Contents/link").path, withDestinationPath: "/tmp")
    #expect(throws: UpdatePackage.Problem.unpack) { try b.open(linked) }
    let plain = b.root.appendingPathComponent("plain/Notes")
    try FileManager.default.createDirectory(at: plain, withIntermediateDirectories: true)
    #expect(throws: UpdatePackage.Problem.unpack) { try b.open(plain) }
}

@Test func previousVersionReturnsOnlyWhenTheNewOneNeverStarts() throws {
    let b = Bundles()
    defer { try? FileManager.default.removeItem(at: b.root) }
    func version(_ app: URL) -> String? {
        NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String
    }
    let current = try b.app("current", "2.0", 2), previous = try b.app("previous", "1.0", 1), gone: pid_t = 99_999_999
    let folder = try UpdateRecovery.makeFolder(for: b.root)
    func finish(running: Bool = false, intact: Bool = true, opening: @escaping (URL) -> Void = { _ in }) -> Bool {
        UpdateRecovery.finish(installed: current, previous: previous, folder: folder, after: gone, patience: 0,
                              open: opening, isIntact: { intact }, isRunning: { running })
    }
    #expect(finish(running: true) && version(current) == "2.0")
    #expect(!finish(intact: false) && version(current) == "2.0")
    #expect(UpdateRecovery.run(["99999999", current.path, previous.path, folder.path]) == 2)
    var opened: [String?] = []
    #expect(finish { opened.append(version($0)) })
    #expect(opened == ["2.0", "1.0"] && version(current) == "1.0" && version(previous) == "2.0")

    // A different copy installed by hand while waiting stays.
    let manual = try b.app("manual", "3.0", 3)
    #expect(finish { _ in
        try? FileManager.default.moveItem(at: current, to: b.root.appendingPathComponent("aside.app"))
        try? FileManager.default.moveItem(at: manual, to: current)
    })
    #expect(version(current) == "3.0")
    #expect(UpdateRecovery.remove(folder))
    #expect(finish() && version(current) == "3.0")
}

@Test func cleanupIgnoresFoldersItDidNotMake() throws {
    let name = "SkettoTests." + UUID().uuidString, defaults = try #require(UserDefaults(suiteName: name))
    let other = FileManager.default.temporaryDirectory.appendingPathComponent("SkettoOther-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.removeItem(at: other)
        defaults.removePersistentDomain(forName: name)
    }
    let app = URL(fileURLWithPath: "/Applications/SkettoExample.app")
    UpdateRecovery.remember(other, for: app, in: defaults)
    UpdateRecovery.confirmLaunch(of: app, in: defaults)
    #expect(FileManager.default.fileExists(atPath: other.path))
    let own = try UpdateRecovery.makeFolder(for: other)
    UpdateRecovery.remember(own, for: app, in: defaults)
    UpdateRecovery.confirmLaunch(of: URL(fileURLWithPath: "/tmp/SkettoCopy.app"), in: defaults)
    #expect(FileManager.default.fileExists(atPath: own.path))
    UpdateRecovery.confirmLaunch(of: app, in: defaults)
    #expect(!FileManager.default.fileExists(atPath: own.path))
}

@Test func downloadsStopAtTheLimit() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SkettoLimit-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appendingPathComponent("source"), target = folder.appendingPathComponent("target")
    try Data(count: 200_000).write(to: source)
    try await LimitedDownload.save(source, to: target, limit: 200_000)
    #expect(try Data(contentsOf: target).count == 200_000)
    await #expect(throws: UpdatePackage.Problem.unpack) {
        try await LimitedDownload.save(source, to: folder.appendingPathComponent("second"), limit: 100_000)
    }
}

@Test func quittingWaitsForTheWatcherToReportIn() throws {
    func helper(_ script: String) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script]
        return p
    }
    try UpdateRecovery.start(helper("printf '\\001'"))
    #expect(throws: UpdatePackage.Problem.replace) { try UpdateRecovery.start(helper("exit 2")) }
    #expect(throws: UpdatePackage.Problem.replace) { try UpdateRecovery.start(helper("echo failed")) }
    let stuck = helper("exec sleep 30")
    #expect(throws: UpdatePackage.Problem.replace) { try UpdateRecovery.start(stuck, patience: 1) }
    stuck.waitUntilExit()
    #expect(stuck.terminationReason == .uncaughtSignal)
}

@Test @MainActor func newVersionsAreAnnouncedUntilSeen() async throws {
    let name = "SkettoTests." + UUID().uuidString, defaults = try #require(UserDefaults(suiteName: name))
    defer { UserDefaults.standard.removePersistentDomain(forName: name) }
    let plain = String(localized: "Check for Updates…", bundle: .sketto)
    func updater(_ version: String, next: String? = nil) -> Updater {
        var info: [String: Any] = ["CFBundleShortVersionString": version, "CFBundleVersion": "1"]
        info["SkettoPreviewUpdate"] = next.map { "/nowhere/\($0).zip" }
        return Updater(info: info, isPreview: next != nil, defaults: defaults)
    }
    let first = updater("1.0", next: "2.0")
    #expect(first.needsChoice && first.notice == nil && first.title == plain)
    defaults.set(true, forKey: "checkForUpdates")
    #expect(!first.needsChoice)
    var changes = 0
    first.onChange = { changes += 1 }
    await first.check()
    #expect(first.notice == "2.0" && first.title != plain && changes == 1)

    // The next launch announces it before asking again, and stops once it has been seen.
    let second = updater("1.0", next: "2.0")
    #expect(second.notice == "2.0")
    second.dismiss("2.0")
    #expect(second.notice == nil && second.title != plain)
    let third = updater("1.0", next: "3.0")
    await third.check()
    #expect(third.notice == "3.0")
    defaults.set(false, forKey: "checkForUpdates")
    #expect(third.notice == nil && !third.needsChoice)

    // Updating clears it without another check.
    defaults.set(true, forKey: "checkForUpdates")
    #expect(updater("3.0").notice == nil && updater("3.0").title == plain)
}
