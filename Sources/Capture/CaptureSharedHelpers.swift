// Super Notch — Tiện ích dùng chung cho hệ toạ độ màn hình, tên tệp và đường dẫn trong Capture/Recording.

import AppKit
import CoreGraphics
import Foundation

enum CaptureCoords {
    private static let timestampFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return df
    }()

    static func displayID(for screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
            .map { CGDirectDisplayID($0.uint32Value) }
    }

    static var primaryDisplayHeight: CGFloat {
        (NSScreen.screens.first(where: { $0.frame.origin == .zero }) ?? NSScreen.screens.first)?.frame.height ?? 0
    }

    static func quartzToAppKit(_ r: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: primaryHeight - r.maxY, width: r.width, height: r.height)
    }

    static func defaultTimestampName(prefix: String = "SuperNotch") -> String {
        "\(prefix) \(timestampFormatter.string(from: Date()))"
    }

    static func defaultFilename(ext: String, prefix: String = "SuperNotch") -> String {
        "\(defaultTimestampName(prefix: prefix)).\(ext)"
    }

    static func uniqueFileURL(in dir: URL, baseName: String, ext: String) -> URL {
        var candidate = dir.appendingPathComponent("\(baseName).\(ext)")
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(baseName) (\(n)).\(ext)")
            n += 1
        }
        return candidate
    }
}
