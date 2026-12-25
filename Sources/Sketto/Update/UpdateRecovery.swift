import AppKit

/// Keeps the previous version until the new one has started, and puts it back if it never does.
/// The previous version's own executable does the watching, so it still works if the new one is broken.
enum UpdateRecovery {
    static let command = "finish-update"
    private static let prefix = "SkettoUpdate-"
    private static let marker = "previous-version"
    private static let key = "previousVersionFolder", targetKey = "updatedApp"

    /// Creates a private folder on the app's volume, so bundles can be swapped in one step.
    static func makeFolder(for app: URL) throws -> URL {
        let parent = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        let folder = parent.appendingPathComponent(prefix + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try Data().write(to: folder.appendingPathComponent(marker))
        return folder
    }
    /// Only ever deletes a folder made by `makeFolder`, whatever the stored path says.
    @discardableResult
    static func remove(_ folder: URL) -> Bool {
        guard isOwn(folder) else { return false }
        try? FileManager.default.removeItem(at: folder)
        rmdir(folder.deletingLastPathComponent().path)
        return true
    }

    private static func isOwn(_ folder: URL) -> Bool {
        let name = folder.lastPathComponent
        return name.hasPrefix(prefix) && UUID(uuidString: String(name.dropFirst(prefix.count))) != nil
            && (try? folder.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false
            && FileManager.default.fileExists(atPath: folder.appendingPathComponent(marker).path)
    }

    static func remember(_ folder: URL, for app: URL, in defaults: UserDefaults = .standard) {
        defaults.set(folder.path, forKey: key)
        defaults.set(app.resolvingSymlinksInPath().path, forKey: targetKey)
    }
    static func forget(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: targetKey)
    }
    /// Starting the updated app ends the watch. Another copy elsewhere shares these settings but not the update.
    static func confirmLaunch(of app: URL = Bundle.main.bundleURL, in defaults: UserDefaults = .standard) {
        guard let path = defaults.string(forKey: key),
              defaults.string(forKey: targetKey) == app.resolvingSymlinksInPath().path else { return }
        forget(in: defaults)
        remove(URL(fileURLWithPath: path))
    }

    static func watch(_ installed: URL, previous: URL, folder: URL, after pid: pid_t) throws {
        let helper = Process()
        helper.executableURL = previous.appendingPathComponent("Contents/MacOS/" + (Bundle.main.executableURL?.lastPathComponent ?? "Sketto"))
        helper.arguments = [command, String(pid), installed.path, previous.path, folder.path]
        try start(helper)
    }
    /// Returns once the helper has checked the update and reported that it is watching.
    static func start(_ helper: Process, patience: Int32 = 10) throws {
        let pipe = Pipe()
        helper.standardOutput = pipe
        try helper.run()
        try? pipe.fileHandleForWriting.close()
        let output = pipe.fileHandleForReading.fileDescriptor
        var ready = pollfd(fd: output, events: Int16(POLLIN), revents: 0), byte: UInt8 = 0
        guard poll(&ready, 1, patience * 1000) == 1, read(output, &byte, 1) == 1, byte == 1 else {
            helper.terminate()
            throw UpdatePackage.Problem.replace
        }
    }
    static func run(_ arguments: [String]) -> Int32 {
        guard arguments.count == 4, let pid = pid_t(arguments[0]) else { return 2 }
        let installed = URL(fileURLWithPath: arguments[1]).resolvingSymlinksInPath()
        let previous = URL(fileURLWithPath: arguments[2]).resolvingSymlinksInPath()
        let folder = URL(fileURLWithPath: arguments[3]).resolvingSymlinksInPath()
        // Remember which file is about to be checked, so a later replacement is never mistaken for it.
        let placed = file(installed)
        // This only ever restores itself, from the update's own folder, over an app by the same developer.
        guard isOwn(folder), previous.path.hasPrefix(folder.path + "/"),
              Bundle.main.bundleURL.resolvingSymlinksInPath() == previous,
              let identity = CodeIdentity.stable(of: previous), CodeIdentity.satisfies(identity, installed), let placed else { return 2 }
        try? FileHandle.standardOutput.write(contentsOf: Data([1]))
        return finish(installed: installed, previous: previous, folder: folder, after: pid, placed: placed, open: launch,
                      isIntact: { CodeIdentity.satisfies(identity, previous) }, isRunning: {
            let id = Bundle(url: installed)?.bundleIdentifier ?? ""
            return NSRunningApplication.runningApplications(withBundleIdentifier: id).contains {
                $0.bundleURL?.resolvingSymlinksInPath() == installed.resolvingSymlinksInPath()
            }
        }) ? 0 : 1
    }

    /// Returns false only if the previous version had to be restored and couldn't be.
    static func finish(installed: URL, previous: URL, folder: URL, after pid: pid_t, placed: [UInt64]? = nil, patience: Int = 60,
                       open: (URL) -> Void, isIntact: () -> Bool, isRunning: () -> Bool) -> Bool {
        let placed = placed ?? file(installed)
        while kill(pid, 0) == 0 { usleep(100_000) }
        guard placed != nil, file(installed) == placed else { return true }
        open(installed)
        for _ in 0..<(patience * 5) {
            guard FileManager.default.fileExists(atPath: folder.path) else { return true }
            usleep(200_000)
        }
        // Leave a slow launch alone, and anything the person installed in the meantime.
        guard !isRunning(), FileManager.default.fileExists(atPath: folder.path),
              file(installed) == placed else { return true }
        guard isIntact(), UpdatePackage.swap(previous, installed) else { return false }
        open(installed)
        return true
    }
    static func file(_ url: URL) -> [UInt64]? {
        var info = stat()
        return lstat(url.path, &info) == 0 ? [UInt64(info.st_ino), UInt64(bitPattern: Int64(info.st_dev))] : nil
    }
    private static func launch(_ app: URL) {
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        open.arguments = [app.path]
        try? open.run()
        open.waitUntilExit()
    }
}

/// Writes a download to disk and stops as soon as it passes the limit.
final class LimitedDownload: NSObject, URLSessionDataDelegate {
    private let file: FileHandle, limit: Int
    private var written = 0, failure: Error?
    private var done: CheckedContinuation<Void, Error>?

    private init(_ file: FileHandle, _ limit: Int) { self.file = file; self.limit = limit }

    static func save(_ source: URL, to target: URL, limit: Int) async throws {
        try Data().write(to: target, options: .withoutOverwriting)
        let download = LimitedDownload(try FileHandle(forWritingTo: target), limit)
        let session = URLSession(configuration: .ephemeral, delegate: download, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        try await withCheckedThrowingContinuation { continuation in
            download.done = continuation
            session.dataTask(with: source).resume()
        }
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { failure = URLError(.badServerResponse) }
        if response.expectedContentLength > Int64(limit) { failure = UpdatePackage.Problem.unpack }
        completionHandler(failure == nil ? .allow : .cancel)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil else { return }
        written += data.count
        do {
            guard written <= limit else { throw UpdatePackage.Problem.unpack }
            try file.write(contentsOf: data)
        } catch {
            failure = error
            dataTask.cancel()
        }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        try? file.close()
        if let problem = failure ?? error { done?.resume(throwing: problem) } else { done?.resume() }
        done = nil
    }
}
