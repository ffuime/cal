import CoreGraphics
import Foundation
import UIKit

/// What the app hands to the widget. Apple's events aren't in here: the widget reads those from EventKit itself.
struct WidgetSnapshot: Codable, Equatable {
    struct Event: Codable, Equatable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let isAllDay: Bool
    }

    var weekStart = 1
    var hiddenCalendars: [String] = []
    var holidayCalendar = ""
    var sharedEvents: [Event] = []
    /// yyyy-MM-dd of each 会う日.
    var meetDays: [String] = []

    private static var file: URL? { AppGroup.container?.appending(path: "widget.json") }

    static func load() -> WidgetSnapshot {
        guard let file, let data = try? Data(contentsOf: file) else { return WidgetSnapshot() }
        return (try? JSONDecoder().decode(WidgetSnapshot.self, from: data)) ?? WidgetSnapshot()
    }

    func save() {
        guard let file = Self.file, let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: file, options: .atomic)
    }
}

/// iOS has no see-through widgets outside the clear Home Screen look, so 「透明」 paints the piece of wallpaper
/// behind the widget. Until that piece is registered the widget is solid `marker`, which the app finds in a screenshot.
enum TransparentBackground {
    enum Size: String, CaseIterable {
        case medium, large

        var label: String { self == .medium ? "中サイズ" : "大サイズ" }
    }

    static let marker = UIColor(red: 1, green: 0, blue: 1, alpha: 1)

    private static func file(_ size: Size) -> URL? {
        AppGroup.container?.appending(path: "transparent-\(size.rawValue).png")
    }

    static func image(_ size: Size) -> UIImage? {
        file(size).flatMap { UIImage(contentsOfFile: $0.path) }
    }

    static func save(_ image: CGImage, for size: Size) throws {
        guard let file = file(size), let data = UIImage(cgImage: image).pngData() else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: file, options: .atomic)
    }

    static func remove(_ size: Size) {
        if let file = file(size) { try? FileManager.default.removeItem(at: file) }
    }

    /// Whether white text reads better on it.
    static func isDark(_ image: UIImage) -> Bool {
        guard let cgImage = image.cgImage, let pixel = pixels(of: cgImage, width: 1, height: 1) else { return false }
        let luminance = 0.299 * Double(pixel[0]) + 0.587 * Double(pixel[1]) + 0.114 * Double(pixel[2])
        return luminance < 150
    }

    /// The marker-colored widget in a screenshot.
    static func markerRect(in image: CGImage) -> CGRect? {
        let width = image.width, height = image.height
        guard let data = pixels(of: image, width: width, height: height) else { return nil }
        func isMarker(_ x: Int, _ y: Int) -> Bool {
            let i = (y * width + x) * 4
            return data[i] > 210 && data[i + 1] < 80 && data[i + 2] > 210
        }
        let rows = longestRun(count: height) { y in
            var hits = 0
            for x in 0..<width where isMarker(x, y) { hits += 1 }
            return hits * 10 > width * 3
        }
        guard let rows, rows.count * 20 > height else { return nil }
        let columns = longestRun(count: width) { x in
            var hits = 0
            for y in rows where isMarker(x, y) { hits += 1 }
            return hits * 10 > rows.count * 3
        }
        guard let columns else { return nil }
        return CGRect(x: columns.lowerBound, y: rows.lowerBound, width: columns.count, height: rows.count)
    }

    private static func longestRun(count: Int, where matches: (Int) -> Bool) -> Range<Int>? {
        var best: Range<Int>?
        var start: Int?
        for i in 0...count {
            if i < count, matches(i) {
                if start == nil { start = i }
            } else if let from = start {
                if i - from > (best?.count ?? 0) { best = from..<i }
                start = nil
            }
        }
        return best
    }

    /// RGBA bytes in sRGB, top row first.
    private static func pixels(of image: CGImage, width: Int, height: Int) -> [UInt8]? {
        var data = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = data.withUnsafeMutableBytes { buffer -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  )
            else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? data : nil
    }
}
