import GameCore
import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255)
    }
}

/// A warm, limited palette in the spirit of 16-bit farm games.
enum Palette {
    static let paper = Color(hex: 0xF6E7C1)
    static let panel = Color(hex: 0xFFF8E6)
    static let ink = Color(hex: 0x4A2F23)
    static let inkSoft = Color(hex: 0x8A6A55)
    static let leaf = Color(hex: 0x5FA04A)
    static let leafDark = Color(hex: 0x3D7636)
    static let heart = Color(hex: 0xE4577A)
    static let sun = Color(hex: 0xF2B63C)
    static let sky = Color(hex: 0x6DB7E3)
    static let wood = Color(hex: 0xB9793F)
    static let empty = Color(hex: 0xE2D2A8)
}

extension NeedKind {
    var color: Color {
        switch self {
        case .cozy: Palette.sun
        case .fed: Color(hex: 0xE8853B)
        case .fresh: Palette.sky
        case .garden: Palette.leaf
        case .together: Palette.heart
        }
    }

    var symbol: String {
        switch self {
        case .cozy: "house.fill"
        case .fed: "fork.knife"
        case .fresh: "bubbles.and.sparkles.fill"
        case .garden: "leaf.fill"
        case .together: "heart.fill"
        }
    }
}

extension Font {
    /// Big titles use Pixelify Sans Bold (its C and G close up below about 26pt).
    /// Everything smaller uses Jersey 15, whose
    /// letters and digits stay distinct at small sizes (it runs small, hence the 1.25).
    static func pixel(_ size: CGFloat, bold: Bool = false) -> Font {
        bold && size >= 26
            ? .custom("PixelifySans-Bold", size: size)
            : .custom("Jersey15-Regular", size: size * 1.25)
    }
}

/// A chunky bordered box with a hard drop shadow, like an old dialog window.
struct PixelPanel: ViewModifier {
    var fill: Color = Palette.panel
    var padding: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(Palette.ink).offset(y: 4)
                    RoundedRectangle(cornerRadius: 6).fill(fill)
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.ink, lineWidth: 3)
                })
            .padding(.bottom, 4)
    }
}

extension View {
    func pixelPanel(fill: Color = Palette.panel, padding: CGFloat = 14) -> some View {
        modifier(PixelPanel(fill: fill, padding: padding))
    }

    /// Keeps lists a comfortable width and centred on wide screens, such as an unfolded iPhone Duo.
    func readableColumn(_ width: CGFloat = 620) -> some View {
        frame(maxWidth: width).frame(maxWidth: .infinity)
    }

    /// The paper-coloured page every screen sits on.
    func farmPage() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(Palette.paper.ignoresSafeArea())
            .foregroundStyle(Palette.ink)
            .font(.pixel(17))
    }
}

struct PixelButtonStyle: ButtonStyle {
    var fill: Color = Palette.leaf
    var compact = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .font(.pixel(compact ? 15 : 18, bold: true))
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 12 : 18)
            .padding(.vertical, compact ? 7 : 11)
            .frame(maxWidth: compact ? nil : .infinity)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(Palette.ink).offset(y: pressed ? 0 : 4)
                    RoundedRectangle(cornerRadius: 6).fill(isEnabled ? fill : Palette.inkSoft.opacity(0.5))
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.ink, lineWidth: 3)
                })
            .offset(y: pressed ? 4 : 0)
            .padding(.bottom, 4)
            .animation(.snappy(duration: 0.08), value: pressed)
    }
}

/// A bar made of ten blocks rather than a smooth fill.
struct BlockBar: View {
    var value: Double  // 0...1
    var color: Color
    var blocks = 10

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<blocks, id: \.self) { index in
                Rectangle()
                    .fill(Double(index) < (value * Double(blocks)).rounded() ? color : Palette.empty)
                    .frame(height: 12)
            }
        }
        .padding(2)
        .background(Palette.ink)
        .accessibilityElement()
        .accessibilityValue("\(Int(value * 100)) percent")
    }
}

struct Chip: View {
    var symbol: String
    var text: String
    var color: Color

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text).font(.pixel(17, bold: true)).monospacedDigit()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(Palette.panel)
                RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.ink, lineWidth: 2)
            })
    }
}

struct SectionTitle: View {
    var text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(.pixel(14, bold: true))
            .foregroundStyle(Palette.inkSoft)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
    }
}

struct PixelField: View {
    var title: String
    @Binding var text: String
    var secure = false

    var body: some View {
        Group {
            if secure {
                SecureField(title, text: $text)
            } else {
                TextField(title, text: $text)
            }
        }
        .font(.pixel(18))
        .padding(10)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 6).fill(.white)
                RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.ink, lineWidth: 2)
            })
    }
}

enum Haptic {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}
