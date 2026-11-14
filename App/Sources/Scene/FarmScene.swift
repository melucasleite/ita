import GameCore
import SpriteKit
import SwiftUI

/// The farm: a 256×256 pixel scene with Ita in the yard. Mood sets how lively
/// she is and what the weather does; the real clock and calendar set the light
/// and the season; her level decides what has been built around her; and each
/// evolution rebuilds the farm itself, from a wooden barn up to a golden palace.
final class FarmScene: SKScene {
    struct Look: Equatable {
        var mood: Mood = .happy
        var phase: DayPhase = .day
        var season: Season = .summer
        var stage: Stage = .sprout
        var level = 1
        var equipped: [String: String] = [:]
    }

    static let side: CGFloat = 256
    /// Ita is drawn at twice her native size so she is the star of the scene.
    static let mikaScale: CGFloat = 2

    var onPet: (() -> Void)?

    private let background = SKSpriteNode()
    private let mika = SKSpriteNode()
    private let companion = SKSpriteNode()
    private let props = SKNode()
    private let light = SKSpriteNode(color: .white, size: CGSize(width: side, height: side))
    private let clouds = SKSpriteNode(color: .gray, size: CGSize(width: side, height: side))
    private var rain: SKEmitterNode?
    private var seasonal: SKEmitterNode?
    private var sparkles: SKEmitterNode?
    private var look = Look()
    private var built = false
    private let ground = CGPoint(x: 128, y: 62)
    private let companionSpot = CGPoint(x: 82, y: 46)

    /// Where each farm piece stands (its bottom centre) and how big it is drawn.
    private static let propSpots: [(id: String, position: CGPoint, scale: CGFloat)] = [
        ("windmill", CGPoint(x: 180, y: 150), 0.5),
        ("apple_tree", CGPoint(x: 224, y: 114), 0.8),
        ("veg_patch", CGPoint(x: 176, y: 92), 0.6),
        ("flowerbed", CGPoint(x: 72, y: 92), 0.5),
        ("pond", CGPoint(x: 128, y: 6), 0.8),
    ]

    override init() {
        super.init(size: CGSize(width: Self.side, height: Self.side))
        scaleMode = .aspectFill
        backgroundColor = UIColor(Palette.leaf)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    override func didMove(to view: SKView) {
        guard !built else { return }
        built = true

        background.size = size
        background.position = CGPoint(x: size.width / 2, y: size.height / 2)
        background.zPosition = 0
        addChild(background)
        addChild(props)

        addWithShadow(mika, at: ground, shadowWidth: 56, shadowName: nil)
        addWithShadow(companion, at: companionSpot, shadowWidth: 30, shadowName: "companionShadow")

        for overlay in [clouds, light] {
            overlay.position = CGPoint(x: size.width / 2, y: size.height / 2)
            overlay.zPosition = 20
            overlay.alpha = 0
            addChild(overlay)
        }

        apply(look, force: true)
    }

    private func addWithShadow(_ node: SKSpriteNode, at spot: CGPoint, shadowWidth: CGFloat, shadowName: String?) {
        let shadow = SKShapeNode(ellipseOf: CGSize(width: shadowWidth, height: shadowWidth / 4.5))
        shadow.fillColor = UIColor.black.withAlphaComponent(0.22)
        shadow.strokeColor = .clear
        shadow.position = spot
        shadow.zPosition = Self.depth(spot.y) - 0.01
        shadow.name = shadowName
        addChild(shadow)
        node.position = spot
        node.zPosition = Self.depth(spot.y)
        addChild(node)
    }

    /// Things lower on the screen are nearer, so they are drawn on top.
    private static func depth(_ y: CGFloat) -> CGFloat { 10 - y / 100 }

    // MARK: - State

    func apply(_ newLook: Look, force: Bool = false) {
        guard force || newLook != look else { return }
        let old = look
        look = newLook
        guard built else { return }

        showMika(.stand)
        if force || old.stage != look.stage { showBackground(animated: !force) }
        if force || old.level != look.level { layOutProps() }
        if force || old.equipped != look.equipped || old.level != look.level { showCompanion() }
        if force || old.season != look.season { showSeason() }
        if force || old.stage != look.stage { showSparkles() }

        if look.phase != .day { light.color = Self.lightColor(look.phase) }
        light.run(.fadeAlpha(to: Self.lightAlpha(look.phase), duration: 0.6))

        let weather = look.mood.weather
        clouds.color = UIColor(red: 0.42, green: 0.47, blue: 0.56, alpha: 1)
        clouds.run(.fadeAlpha(to: weather == .sunny ? 0 : weather == .cloudy ? 0.16 : 0.28, duration: 0.6))
        setRain(weather == .drizzle)

        startIdle()
    }

    private static func lightColor(_ phase: DayPhase) -> UIColor {
        switch phase {
        case .morning: UIColor(red: 1, green: 0.86, blue: 0.55, alpha: 1)
        case .day: .white
        case .evening: UIColor(red: 1, green: 0.52, blue: 0.27, alpha: 1)
        case .night: UIColor(red: 0.07, green: 0.1, blue: 0.3, alpha: 1)
        }
    }

    private static func lightAlpha(_ phase: DayPhase) -> CGFloat {
        switch phase {
        case .morning: 0.1
        case .day: 0
        case .evening: 0.2
        case .night: 0.4
        }
    }

    // MARK: - The farm itself

    /// Each evolution has its own painting of the farm, all on the same layout.
    static func backgroundName(for stage: Stage) -> String {
        let name = "farm_background_s\(stage.rawValue)"
        return stage > .sprout && UIImage(named: name) != nil ? name : "farm_background"
    }

    private func showBackground(animated: Bool) {
        guard let texture = Self.texture(Self.backgroundName(for: look.stage)) else { return }
        guard animated, let old = background.texture else {
            background.texture = texture
            return
        }
        // Fade the old farm out over the new one.
        let ghost = SKSpriteNode(texture: old, size: background.size)
        ghost.position = background.position
        ghost.zPosition = background.zPosition + 0.01
        addChild(ghost)
        background.texture = texture
        ghost.run(.sequence([.fadeOut(withDuration: 1.2), .removeFromParent()]))
    }

    // MARK: - Ita

    private func showMika(_ pose: MikaSprite.Pose) {
        let image = MikaSprite.image(.init(stage: look.stage, equipped: look.equipped, pose: pose))
        Self.show(image, on: mika, scale: Self.mikaScale)
    }

    /// Puts an image on a node, standing on its lowest visible pixel rather than on
    /// the transparent padding under it.
    private static func show(_ image: UIImage, on node: SKSpriteNode, scale: CGFloat) {
        let texture = SKTexture(image: image)
        texture.filteringMode = .nearest
        node.texture = texture
        node.size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        node.anchorPoint = CGPoint(x: 0.5, y: emptyRowsBelow(image) / image.size.height)
    }

    private func startIdle() {
        mika.removeAction(forKey: "idle")
        removeAction(forKey: "zzz")
        mika.position = ground
        mika.zRotation = 0

        let beat: TimeInterval
        let lift: CGFloat
        switch look.mood {
        case .radiant: (beat, lift) = (0.32, 3)
        case .happy: (beat, lift) = (0.5, 2)
        case .okay: (beat, lift) = (0.9, 1)
        case .sleepy: (beat, lift) = (1.6, 1)
        }

        let up = SKAction.moveBy(x: 0, y: lift, duration: beat)
        up.timingMode = .easeInEaseOut
        var steps: [SKAction] = [up, up.reversed()]
        if look.mood == .radiant {
            // A little skip every few beats.
            steps += [up, up.reversed(), Self.hop(height: 10)]
        }
        mika.run(.repeatForever(.sequence(steps)), withKey: "idle")

        if look.mood == .sleepy {
            mika.zRotation = -0.06
            run(
                .repeatForever(.sequence([.run { [weak self] in self?.floatZ() }, .wait(forDuration: 1.4)])),
                withKey: "zzz")
        }
    }

    private static func hop(height: CGFloat) -> SKAction {
        let up = SKAction.moveBy(x: 0, y: height, duration: 0.14)
        up.timingMode = .easeOut
        let down = SKAction.moveBy(x: 0, y: -height, duration: 0.16)
        down.timingMode = .easeIn
        return .sequence([up, down])
    }

    /// A happy hop with a burst of hearts: something good just happened.
    func celebrate(hearts: Int = 6) {
        guard built else { return }
        mika.removeAction(forKey: "idle")
        mika.position = ground
        mika.zRotation = 0
        showMika(.happy)
        mika.run(.sequence([Self.hop(height: 16), Self.hop(height: 10), .wait(forDuration: 0.5)])) { [weak self] in
            self?.showMika(.stand)
            self?.startIdle()
        }
        if !companion.isHidden {
            companion.run(.sequence([.wait(forDuration: 0.15), Self.hop(height: 9), Self.hop(height: 6)]))
        }
        for index in 0..<hearts {
            run(.sequence([
                .wait(forDuration: Double(index) * 0.07),
                .run { [weak self] in self?.floatHeart() },
            ]))
        }
    }

    private func floatHeart() {
        let heart = SKSpriteNode(texture: Self.heartTexture)
        heart.size = CGSize(width: 14, height: 12)
        heart.position = CGPoint(x: ground.x + .random(in: -18...18), y: ground.y + 96)
        heart.zPosition = 15
        addChild(heart)
        let rise = SKAction.moveBy(x: .random(in: -14...14), y: .random(in: 34...52), duration: 0.9)
        rise.timingMode = .easeOut
        heart.run(.sequence([.group([rise, .sequence([.wait(forDuration: 0.5), .fadeOut(withDuration: 0.4)])]), .removeFromParent()]))
    }

    private func floatZ() {
        let z = SKLabelNode(fontNamed: "Jersey15-Regular")
        z.text = "z"
        z.fontSize = 16
        z.fontColor = .white
        z.position = CGPoint(x: ground.x + 26, y: ground.y + 100)
        z.zPosition = 15
        addChild(z)
        z.run(.sequence([
            .group([.moveBy(x: 14, y: 26, duration: 1.6), .fadeOut(withDuration: 1.6), .scale(to: 1.5, duration: 1.6)]),
            .removeFromParent(),
        ]))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let point = touches.first?.location(in: self) else { return }
        if mika.frame.insetBy(dx: -10, dy: -10).contains(point) {
            celebrate(hearts: 3)
            onPet?()
        } else if !companion.isHidden, companion.frame.insetBy(dx: -8, dy: -8).contains(point) {
            companion.run(.sequence([Self.hop(height: 10), Self.hop(height: 6)]))
            onPet?()
        }
    }

    // MARK: - Farm pieces and companion

    /// Everything unlocked so far stays on the farm.
    private func layOutProps() {
        props.removeAllChildren()
        let unlocked = Set(Unlock.unlocked(atLevel: look.level).filter { $0.slot == .farm }.map(\.id))
        for spot in Self.propSpots where unlocked.contains(spot.id) {
            guard let image = UIImage(named: "farm_\(spot.id)") else { continue }
            let node = SKSpriteNode()
            Self.show(image, on: node, scale: spot.scale)
            node.position = spot.position
            node.zPosition = Self.depth(spot.position.y)
            props.addChild(node)
        }
    }

    private func showCompanion() {
        let id = look.equipped[Unlock.Slot.companion.rawValue]
        let unlocked = Unlock.catalog.contains { $0.id == id && $0.level <= look.level }
        let image = unlocked ? id.flatMap { UIImage(named: "pet_\($0)") } : nil
        companion.removeAllActions()
        companion.position = companionSpot
        companion.isHidden = image == nil
        childNode(withName: "companionShadow")?.isHidden = image == nil
        guard let image else { return }
        Self.show(image, on: companion, scale: 1.5)
        // The sprites face left; flip them so the companion looks at Ita.
        companion.xScale = -abs(companion.xScale)
        let up = SKAction.moveBy(x: 0, y: 1.5, duration: 0.45)
        up.timingMode = .easeInEaseOut
        companion.run(.repeatForever(.sequence([
            up, up.reversed(), up, up.reversed(), up, up.reversed(), Self.hop(height: 5), .wait(forDuration: 0.6),
        ])))
    }

    // MARK: - Weather, season and sparkle

    private func setRain(_ on: Bool) {
        if !on {
            rain?.particleBirthRate = 0
            rain?.run(.sequence([.wait(forDuration: 1.5), .removeFromParent()]))
            rain = nil
            return
        }
        guard rain == nil else { return }
        let emitter = SKEmitterNode()
        emitter.particleTexture = Self.dropTexture
        emitter.particleBirthRate = 55
        emitter.particleLifetime = 1.3
        emitter.particleSpeed = 230
        emitter.particleSpeedRange = 40
        emitter.emissionAngle = -.pi / 2 - 0.18
        emitter.particleAlpha = 0.7
        emitter.particlePositionRange = CGVector(dx: size.width * 1.3, dy: 0)
        emitter.position = CGPoint(x: size.width / 2 + 20, y: size.height + 8)
        emitter.zPosition = 21
        emitter.advanceSimulationTime(1.5)
        addChild(emitter)
        rain = emitter
    }

    /// Falling leaves in autumn, snow in winter, petals in spring.
    private func showSeason() {
        seasonal?.removeFromParent()
        seasonal = nil
        let texture: SKTexture
        let rate: CGFloat
        switch look.season {
        case .summer: return
        case .autumn: (texture, rate) = (Self.leafTexture, 2.2)
        case .winter: (texture, rate) = (Self.snowTexture, 7)
        case .spring: (texture, rate) = (Self.petalTexture, 2.5)
        }
        let emitter = SKEmitterNode()
        emitter.particleTexture = texture
        emitter.particleBirthRate = rate
        emitter.particleLifetime = 9
        emitter.particleSpeed = 30
        emitter.particleSpeedRange = 12
        emitter.emissionAngle = -.pi / 2 - 0.35
        emitter.emissionAngleRange = 0.5
        emitter.xAcceleration = -3
        emitter.particleRotationRange = look.season == .winter ? 0 : .pi
        emitter.particleRotationSpeed = look.season == .winter ? 0 : 1.2
        emitter.particleAlphaSequence = SKKeyframeSequence(keyframeValues: [1, 1, 0], times: [0, 0.85, 1])
        emitter.particlePositionRange = CGVector(dx: size.width * 1.4, dy: 0)
        emitter.position = CGPoint(x: size.width / 2 + 30, y: size.height + 6)
        emitter.zPosition = 19
        emitter.advanceSimulationTime(9)
        addChild(emitter)
        seasonal = emitter
    }

    /// The Harvest Queen glints now and then; Golden Ita glitters.
    private func showSparkles() {
        sparkles?.removeFromParent()
        sparkles = nil
        guard look.stage >= .harvestQueen else { return }
        let emitter = SKEmitterNode()
        emitter.particleTexture = Self.sparkleTexture
        emitter.particleBirthRate = look.stage == .golden ? 5 : 1.5
        emitter.particleLifetime = 1.1
        emitter.particleSpeed = 10
        emitter.emissionAngleRange = .pi * 2
        emitter.particleAlphaSequence = SKKeyframeSequence(keyframeValues: [0, 1, 0], times: [0, 0.4, 1])
        emitter.particlePositionRange = CGVector(dx: 70, dy: 110)
        emitter.position = CGPoint(x: ground.x, y: ground.y + 62)
        emitter.zPosition = 16
        addChild(emitter)
        sparkles = emitter
    }

    // MARK: - Textures

    private static func texture(_ name: String) -> SKTexture? {
        guard let image = UIImage(named: name) else { return nil }
        let texture = SKTexture(image: image)
        texture.filteringMode = .nearest
        return texture
    }

    /// How many fully transparent pixel rows sit under the artwork.
    private static func emptyRowsBelow(_ image: UIImage) -> CGFloat {
        guard let cgImage = image.cgImage else { return 0 }
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard
            let context = CGContext(
                data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return 0 }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        for row in stride(from: height - 1, through: 0, by: -1) {
            for column in 0..<width where pixels[(row * width + column) * 4 + 3] > 24 {
                return CGFloat(height - 1 - row) * image.size.height / CGFloat(height)
            }
        }
        return 0
    }

    private static func pixelTexture(_ rows: [String], color: UIColor) -> SKTexture {
        let size = CGSize(width: rows[0].count, height: rows.count)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            for (y, row) in rows.enumerated() {
                for (x, cell) in row.enumerated() where cell == "1" {
                    context.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
        let texture = SKTexture(image: image)
        texture.filteringMode = .nearest
        return texture
    }

    private static let heartTexture = pixelTexture(
        ["0110110", "1111111", "1111111", "0111110", "0011100", "0001000"],
        color: UIColor(Palette.heart))
    private static let dropTexture = pixelTexture(
        ["1", "1", "1", "1"], color: UIColor(red: 0.78, green: 0.88, blue: 1, alpha: 1))
    private static let leafTexture = pixelTexture(
        ["0110", "1111", "0110"], color: UIColor(red: 0.89, green: 0.47, blue: 0.15, alpha: 1))
    private static let snowTexture = pixelTexture(["11", "11"], color: .white)
    private static let petalTexture = pixelTexture(
        ["011", "111", "110"], color: UIColor(red: 0.98, green: 0.72, blue: 0.82, alpha: 1))
    private static let sparkleTexture = pixelTexture(
        ["00100", "00100", "11111", "00100", "00100"], color: UIColor(red: 1, green: 0.9, blue: 0.45, alpha: 1))
}
