import AppKit
import ImageIO

/// Lets the user drag over part of the screen with the system's own screenshot tool and returns that image.
/// The file is private to the user and is deleted as soon as it has been read.
@MainActor
enum ScreenTextCapture {
    enum Failure: Error, Equatable { case permissionMissing, captureFailed }

    /// nil when the user pressed Esc instead of choosing an area.
    static func selectArea(
        with tool: URL = URL(fileURLWithPath: "/usr/sbin/screencapture"),
        isAllowed: () -> Bool = { CGPreflightScreenCaptureAccess() },
        askForAccess: () -> Void = { CGRequestScreenCaptureAccess() }   // shows the system dialog once, and lists GlossPop in Settings
    ) async throws -> CGImage? {
        guard isAllowed() else {
            askForAccess()
            throw Failure.permissionMissing
        }
        return try await capture(with: tool)
    }

    /// Runs `tool` with the path to write the image to as its last argument.
    static func capture(with tool: URL) async throws -> CGImage? {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GlossPop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("area.png")
        try await run(tool, arguments: ["-i", "-x", "-o", file.path])
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        guard let image = image(at: file) else { throw Failure.captureFailed }
        return image
    }

    /// Decoded at once, because the file is gone by the time the image is used.
    static func image(at file: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    private static func run(_ executable: URL, arguments: [String]) async throws {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            process.terminationHandler = { _ in continuation.resume() }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
