import PianoCore
import SwiftUI
import UIKit

/// Recital Stand tokens (docs/design/DESIGN.md), light and dark. Defined in code rather than an
/// asset catalog so the project stays plain text (DECISIONS D25).
enum Theme {
    static let paper = Color(light: 0xF7F2E8, dark: 0x15120F)
    static let sheet = Color(light: 0xFDFAF3, dark: 0x1B1713)
    static let fall = Color(light: 0xF0E9DC, dark: 0x110E0C)
    static let card = Color(light: 0xFFFDF8, dark: 0x241E19)
    static let chip = Color(light: 0xEDE6D9, dark: 0x2A231D)
    static let ink = Color(light: 0x1E1A17, dark: 0xF2EADC)
    static let ink2 = Color(light: 0x5E544B, dark: 0xB9AC9B)
    static let ink3 = Color(light: 0x978B7F, dark: 0x7A6E62)
    static let line = Color(light: 0xE2D9C9, dark: 0x362E27)
    static let staff = Color(light: 0x26201B, dark: 0xD8CDBC)
    static let walnut = Color(light: 0x2E2119, dark: 0x0F0B09)
    static let walnut2 = Color(light: 0x3D2C21, dark: 0x1B140F)
    static let felt = Color(light: 0x4A2A22, dark: 0x3A211B)
    static let keyW = Color(light: 0xFFFDF7, dark: 0xE8DECD)
    static let keyEdge = Color(light: 0xD3C8B7, dark: 0xA99D8C)
    static let keyB = Color(light: 0x1B1613, dark: 0x0B0908)
    static let keyB2 = Color(light: 0x3B322C, dark: 0x2A231E)
    static let keyLabel = Color(light: 0x6E6257, dark: 0x675B50)
    static let rh = Color(light: 0x2F6BEA, dark: 0x6E9BFF)
    static let rhSoft = Color(light: 0xE2EAFD, dark: 0x1D2944)
    static let rhKey = Color(light: 0x2F6BEA, dark: 0x4A7BF0)
    static let lh = Color(light: 0x8A43D6, dark: 0xB98AF5)
    static let lhSoft = Color(light: 0xEFE4FB, dark: 0x2C2140)
    static let lhKey = Color(light: 0x8A43D6, dark: 0x9B5BE6)
    static let perfect = Color(light: 0x1E9E4A, dark: 0x3DD47F)
    static let good = Color(light: 0x7CB83A, dark: 0xB6E36A)
    static let goodInk = Color(light: 0x3F7D16, dark: 0xB6E36A)
    static let late = Color(light: 0xE39A00, dark: 0xFFC23A)
    static let wrong = Color(light: 0xD7372B, dark: 0xFF5B4C)
    static let miss = Color(light: 0x8F857C, dark: 0x8A7F75)
    static let brass = Color(light: 0xA8742F, dark: 0xD9A55B)
    static let brassHi = Color(light: 0xC99549, dark: 0xE8BC78)

    static func hand(_ h: PianoCoreHand) -> Color { h == .left ? lh : rh }
    static func handKey(_ h: PianoCoreHand) -> Color { h == .left ? lhKey : rhKey }
    static func handSoft(_ h: PianoCoreHand) -> Color { h == .left ? lhSoft : rhSoft }

    static func serif(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font { .system(size: size, weight: weight, design: .serif) }
    static func rounded(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font { .system(size: size, weight: weight, design: .rounded).monospacedDigit() }
}

typealias PianoCoreHand = Song.Hand

extension Color {
    init(light: UInt32, dark: UInt32) {
        self = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// 34 pt control capsule with a 44 pt hit area (DESIGN "Build notes").
struct CapsuleButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, 14)
            .frame(height: 34)
            .foregroundStyle(prominent ? Theme.card : Theme.ink)
            .background(Capsule().fill(prominent ? Theme.ink : Theme.chip))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}
