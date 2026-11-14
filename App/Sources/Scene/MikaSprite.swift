import GameCore
import SwiftUI
import UIKit

/// Builds Ita's picture from two layers:
///   1. a full-body sprite. Each evolution has its own body (longer hair, a finer
///      hat, jewellery), drawn once per outfit and pose;
///   2. an optional charm pinned to the hat band.
/// The hat is found by scanning the sprite, so the charm lines up on every body.
enum MikaSprite {
    enum Pose: String { case stand, happy }

    struct Look: Hashable {
        var stage: Stage = .sprout
        var outfit: String?
        var charm: String?
        var pose: Pose = .stand

        init(stage: Stage = .sprout, outfit: String? = nil, charm: String? = nil, pose: Pose = .stand) {
            self.stage = stage
            self.outfit = outfit
            self.charm = charm
            self.pose = pose
        }

        init(stage: Stage, equipped: [String: String], pose: Pose = .stand) {
            self.init(
                stage: stage, outfit: equipped[Unlock.Slot.outfit.rawValue],
                charm: equipped[Unlock.Slot.charm.rawValue], pose: pose)
        }
    }

    private static var cache: [Look: UIImage] = [:]

    static func image(_ look: Look) -> UIImage {
        if let cached = cache[look] { return cached }
        let image = compose(look) ?? UIImage(named: "mika_stage0") ?? UIImage()
        cache[look] = image
        return image
    }

    // MARK: - Composition

    /// The sprite for this stage, outfit and pose. Stage 0 art has no stage in its name.
    private static func baseName(_ look: Look) -> String {
        let pose = look.pose.rawValue
        let stage = look.stage.rawValue
        var names: [String] = []
        if let outfit = look.outfit {
            if stage > 0 { names.append("mika_s\(stage)_\(outfit)_\(pose)") }
            names.append("mika_\(outfit)_\(pose)")
        }
        if stage > 0 { names.append("mika_s\(stage)_\(pose)") }
        return names.first { UIImage(named: $0) != nil } ?? (look.pose == .happy ? "mika_happy" : "mika_stage0")
    }

    private static func compose(_ look: Look) -> UIImage? {
        guard var canvas = Bitmap(named: baseName(look)) else { return nil }
        if let charm = look.charm, let art = Charm.art[charm], let hat = canvas.hatTop() {
            let bitmap = Bitmap(rows: art.rows, palette: Charm.palette)
            canvas.draw(bitmap, x: hat.centre + art.dx, y: hat.row + art.dy)
        }
        return canvas.image
    }
}

/// Tiny hand-drawn hat charms. Each character is one pixel; see `palette`.
private enum Charm {
    struct Art {
        let rows: [String]
        /// Offset of the top-left corner from the centre of the hat's top row.
        let dx: Int
        let dy: Int
    }

    static let palette: [Character: UInt32] = [
        "#": 0x2A1A14FF, "r": 0xD9363EFF, "R": 0xF2686EFF, "w": 0xFFFFFFFF, "y": 0xF7CE46FF,
        "Y": 0xFFE889FF, "g": 0x4F9A3EFF, "p": 0xF08BB0FF, "o": 0xC8901FFF, "b": 0x58B7E8FF,
    ]

    static let art: [String: Art] = [
        "bow_red": Art(
            rows: [
                "##.....##",
                "#R#...#R#",
                "#rR###Rr#",
                "#rr#r#rr#",
                "#R#.#.#R#",
                "##.....##",
            ], dx: -13, dy: 2),
        "daisy_pin": Art(
            rows: [
                ".#w#.",
                "#wyw#",
                ".#w#.",
            ], dx: 4, dy: 3),
        "flower_crown": Art(
            rows: [
                ".p..w..y..p..w..y..p.",
                "pyp.wyw.yry.pyp.wyw.yr",
                "gpggwggyggpggwggyggpg",
            ], dx: -10, dy: 3),
        "ribbon_gold": Art(
            rows: [
                "YYYYYYYYYYYYYYYYYYYY",
                "yyyyyyyyyyyyyyyyyyyy",
                "oooooooooooooooooooo##",
                "..................#yY#",
                "...................#y#",
            ], dx: -10, dy: 4),
        "crown": Art(
            rows: [
                "#...#...#",
                "#y#y#y#y#",
                "#yYyrYyy#",
                "#########",
            ], dx: -4, dy: 0),
    ]
}

/// A small RGBA pixel grid with just enough operations to layer sprites.
private struct Bitmap {
    var width: Int
    var height: Int
    var pixels: [UInt8]

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
        pixels = [UInt8](repeating: 0, count: width * height * 4)
    }

    init?(named name: String) {
        guard let cgImage = UIImage(named: name)?.cgImage else { return nil }
        self.init(width: cgImage.width, height: cgImage.height)
        guard
            let context = CGContext(
                data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
    }

    init(rows: [String], palette: [Character: UInt32]) {
        self.init(width: rows.map(\.count).max() ?? 0, height: rows.count)
        for (y, row) in rows.enumerated() {
            for (x, character) in row.enumerated() {
                guard let colour = palette[character] else { continue }
                let index = (y * width + x) * 4
                pixels[index] = UInt8(colour >> 24 & 0xFF)
                pixels[index + 1] = UInt8(colour >> 16 & 0xFF)
                pixels[index + 2] = UInt8(colour >> 8 & 0xFF)
                pixels[index + 3] = UInt8(colour & 0xFF)
            }
        }
    }

    func alpha(_ x: Int, _ y: Int) -> UInt8 { pixels[(y * width + x) * 4 + 3] }

    /// Where the crown of the hat starts and its centre. Flowers, wheat and stars
    /// on the crown differ from body to body, but the brim never does: it is the
    /// widest thing in the top of the sprite, and the crown rises nine rows above it.
    func hatTop() -> (row: Int, centre: Int)? {
        var runs: [(length: Int, row: Int, start: Int)] = []
        for y in 0..<min(height, 24) {
            var runStart: Int?
            for x in 0...width {
                let solid = x < width && alpha(x, y) > 40
                if solid, runStart == nil { runStart = x }
                if !solid, let start = runStart {
                    runs.append((x - start, y, start))
                    runStart = nil
                }
            }
        }
        guard let widest = runs.map(\.length).max(), widest >= 20,
            let brim = runs.first(where: { $0.length >= widest - 3 })
        else { return nil }
        return (max(0, brim.row - 9), brim.start + brim.length / 2 - 1)
    }

    /// Paints another bitmap on top; mostly transparent pixels are skipped.
    mutating func draw(_ other: Bitmap, x originX: Int, y originY: Int) {
        for y in 0..<other.height {
            for x in 0..<other.width where other.alpha(x, y) > 40 {
                let targetX = originX + x
                let targetY = originY + y
                guard targetX >= 0, targetX < width, targetY >= 0, targetY < height else { continue }
                let from = (y * other.width + x) * 4
                let to = (targetY * width + targetX) * 4
                for channel in 0..<3 { pixels[to + channel] = other.pixels[from + channel] }
                pixels[to + 3] = 255
            }
        }
    }

    var image: UIImage? {
        var copy = pixels
        guard
            let context = CGContext(
                data: &copy, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let cgImage = context.makeImage()
        else { return nil }
        return UIImage(cgImage: cgImage, scale: 1, orientation: .up)
    }
}

/// Ita as a SwiftUI view, with crisp pixels at any size.
struct MikaView: View {
    var look: MikaSprite.Look

    var body: some View {
        Image(uiImage: MikaSprite.image(look))
            .interpolation(.none)
            .resizable()
            .scaledToFit()
            .accessibilityHidden(true)
    }
}
