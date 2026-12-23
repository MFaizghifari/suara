import AppKit
import ScreenCaptureKit

/// Frontmost-window screenshot via ScreenCaptureKit, downscaled JPEG for the
/// vision model. Requires the Screen Recording permission.
enum Screen {
    static func hasPermission() -> Bool {
        return CGPreflightScreenCaptureAccess()
    }

    static func requestPermission() {
        CGRequestScreenCaptureAccess()
    }

    /// Synchronous capture of the frontmost app's biggest window (fallback:
    /// the display under the mouse), as a <=1568px-wide JPEG.
    static func captureJPEG() -> Data? {
        let semaphore = DispatchSemaphore(value: 0)
        var image: CGImage?
        Task {
            image = try? await captureImage()
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 5)
        guard let image else { return nil }
        return jpegData(from: image, maxWidth: 1568)
    }

    private static func captureImage() async throws -> CGImage? {
        let content = try await SCShareableContent.excludingDesktopWindows(
            true, onScreenWindowsOnly: true)
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier

        let candidates = content.windows.filter { window in
            window.owningApplication?.processID == frontPID && window.windowLayer == 0
                && window.frame.width > 100 && window.frame.height > 100
        }
        if let window = candidates.max(by: {
            $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height
        }) {
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let cfg = SCStreamConfiguration()
            cfg.width = Int(window.frame.width) * 2
            cfg.height = Int(window.frame.height) * 2
            cfg.showsCursor = false
            return try await SCScreenshotManager.captureImage(
                contentFilter: filter, configuration: cfg)
        }

        // fallback: whole display containing the mouse
        let mouse = NSEvent.mouseLocation
        let screen =
            NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let displayID =
            (screen?.deviceDescription[
                NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID)
            ?? CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == displayID })
        else { return nil }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let cfg = SCStreamConfiguration()
        cfg.width = display.width * 2
        cfg.height = display.height * 2
        cfg.showsCursor = false
        return try await SCScreenshotManager.captureImage(
            contentFilter: filter, configuration: cfg)
    }

    private static func jpegData(from image: CGImage, maxWidth: CGFloat) -> Data? {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        var bitmap: NSBitmapImageRep
        if width > maxWidth {
            let newWidth = Int(maxWidth)
            let newHeight = Int(height * maxWidth / width)
            guard
                let resized = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: newWidth, pixelsHigh: newHeight,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)
            else { return nil }
            let context = NSGraphicsContext(bitmapImageRep: resized)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = context
            context?.cgContext.interpolationQuality = .high
            context?.cgContext.draw(
                image, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
            NSGraphicsContext.restoreGraphicsState()
            bitmap = resized
        } else {
            bitmap = NSBitmapImageRep(cgImage: image)
        }
        for quality in [0.7, 0.5, 0.3] {
            if let data = bitmap.representation(
                using: .jpeg, properties: [.compressionFactor: quality]),
                data.count <= 3_500_000
            {
                return data
            }
        }
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.3])
    }
}
