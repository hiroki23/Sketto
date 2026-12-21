import AppKit
import ScreenCaptureKit
import Testing
@testable import Sketto

// Use only the test process's own window. Never request access to the desktop.
@available(macOS 14.4, *)
@Test(.enabled(if: ProcessInfo.processInfo.environment["SKETTO_TEST_WINDOW"] == "1"))
@MainActor func captureOwnWindowAndAnnotateAtBackingResolution() async throws {
    _ = NSApplication.shared
    let rect = CGRect(x: 100, y: 100, width: 168, height: 96)
    let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.hasShadow = true
    window.animationBehavior = .none
    window.backgroundColor = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
    window.ignoresMouseEvents = true
    let lower = NSView(frame: CGRect(x: 0, y: 0, width: rect.width, height: rect.height / 2))
    lower.wantsLayer = true
    lower.layer?.backgroundColor = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1).cgColor
    window.contentView?.addSubview(lower)
    window.orderBack(nil)
    defer { window.close() }
    window.display()
    CATransaction.flush()
    // After other panels have closed the window server can report this new
    // window with a zero frame for a few ticks. Wait for its first real frame.
    let id = CGWindowID(window.windowNumber)
    var content = try await SCShareableContent.currentProcess
    for _ in 0..<20 {
        if content.windows.contains(where: { $0.windowID == id && !$0.frame.isEmpty }) { break }
        try await Task.sleep(for: .milliseconds(50))
        content = try await SCShareableContent.currentProcess
    }
    let own = try #require(content.windows.first { $0.windowID == id })
    let rows = try #require(CGWindowListCopyWindowInfo(.optionIncludingWindow, own.windowID) as? [[String: Any]])
    let candidates = CaptureSource.candidates(in: content, records: rows)
    let target = try #require(candidates.first { $0.id == own.windowID })
    #expect(target.owner == ProcessInfo.processInfo.processIdentifier)
    #expect(target.frame.size == rect.size)
    #expect(WindowCandidate.hit(target.frame.center, in: candidates, excluding: -1) == target)
    let source = CaptureSource(content: content, candidates: candidates)
    #expect(source.under(target.frame.center) == nil)
    let captured = try await source.window(target)
    let pixels = window.convertToBacking(rect).size
    #expect(captured.pixelSize == pixels)
    let x = captured.width / 2
    let top = try colorAt(captured, x, captured.height / 4).color
    let bottom = try colorAt(captured, x, captured.height * 3 / 4).color
    #expect(top.redComponent > 0.85 && top.blueComponent < 0.2)
    #expect(bottom.blueComponent > 0.85 && bottom.redComponent < 0.2)
    let arrow = Mark(.arrow, Paint(), at: CGPoint(x: 4, y: 40), to: CGPoint(x: 150, y: 40))
    let sheet = Sheet(paper: Paper(captured), marks: [arrow])
    let exported = try Files.image(Files.export(Document(sheet), format: .png))
    #expect(exported.pixelSize == pixels)
    #expect(try colorAt(exported, 100, 40) == arrow.style.ink)
}
