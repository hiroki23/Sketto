import AppKit

/// A source such as a photo library can supply the file only after the user drops it.
/// Each drag gets an isolated directory shared by its receivers until the last callback.
final class DropFolder {
    let url: URL

    init(parent: URL = FileManager.default.temporaryDirectory) throws {
        url = parent.appendingPathComponent("sketto-drop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    func read(_ file: URL) throws -> Document {
        guard file.isFileURL,
              file.deletingLastPathComponent().resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path,
              file.resolvingSymlinksInPath().deletingLastPathComponent().path == url.resolvingSymlinksInPath().path,
              try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw SkettoError.unreadable
        }
        return try Files.open(file)
    }
}

extension AppDelegate {
    func drop(_ board: NSPasteboard) {
        guard let promises = board.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver],
              !promises.isEmpty else { receive(board); return }
        do {
            let folder = try DropFolder()
            for receiver in promises {
                receiver.receivePromisedFiles(atDestination: folder.url, options: [:], operationQueue: .main) {
                    [weak self, folder] file, error in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        do {
                            if let error { throw error }
                            let document = try folder.read(file)
                            self.present(document, title: file.deletingPathExtension().lastPathComponent)
                        } catch { showError(error, window: self.current?.window) }
                    }
                }
            }
        } catch { showError(error, window: current?.window) }
    }

    // Services receives the selection on its own pasteboard, without replacing the clipboard.
    @objc(editImage:userData:error:)
    func editImage(_ board: NSPasteboard, userData: String?,
                   error: AutoreleasingUnsafeMutablePointer<NSString?>?) {
        let urls = Clipboard.urls(board)
        if !urls.isEmpty { urls.forEach { open($0) }; return }
        do {
            present(try Clipboard.read(board), title: Files.snapshotName(String(localized: "Selected Image", bundle: .sketto)))
        } catch let failure {
            error?.pointee = failure.localizedDescription as NSString
        }
    }
}
