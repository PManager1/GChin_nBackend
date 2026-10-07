// Generated from tokens.json by build.mjs. Do not edit by hand.
// Drop into the shared BirdyKit package. Light/dark switch automatically with the system setting.
import SwiftUI
import UIKit

public enum BigShiftBrand: String, CaseIterable { case orange; case green }

public struct BigShiftColors {
    public let bg: Color
    public let surface: Color
    public let ink: Color
    public let muted: Color
    public let line: Color
    public let accent: Color
    public let accentFg: Color
    public let accentInk: Color
    public let hot: Color
    public let good: Color
    public let paper: Color
    public let tint: Color

    public static func forBrand(_ brand: BigShiftBrand) -> BigShiftColors {
        switch brand {
        case .orange:
            return BigShiftColors(
                bg: .dynamic(light: 0xF6F5F3, dark: 0x141210),
                surface: .dynamic(light: 0xFFFFFF, dark: 0x1F1B18),
                ink: .dynamic(light: 0x1B1714, dark: 0xF4EFEA),
                muted: .dynamic(light: 0x6E665E, dark: 0xA9A097),
                line: .dynamic(light: 0xE8E3DD, dark: 0x352F2A),
                accent: .dynamic(light: 0xF26B1D, dark: 0xFF8233),
                accentFg: .dynamic(light: 0xFFFFFF, dark: 0x1A0D03),
                accentInk: .dynamic(light: 0xC0500C, dark: 0xFF9C5C),
                hot: .dynamic(light: 0xD7261E, dark: 0xFF6A5E),
                good: .dynamic(light: 0x1F8A4C, dark: 0x52C68E),
                paper: .dynamic(light: 0xFFFCF8, dark: 0x231F1B),
                tint: .dynamic(light: 0xFFF0E4, dark: 0x33241A)
            )
        case .green:
            return BigShiftColors(
                bg: .dynamic(light: 0xF3F5EF, dark: 0x101713),
                surface: .dynamic(light: 0xFFFFFF, dark: 0x18221C),
                ink: .dynamic(light: 0x15211B, dark: 0xE8EEE9),
                muted: .dynamic(light: 0x5A6A61, dark: 0x9AABA1),
                line: .dynamic(light: 0xD6DDD3, dark: 0x2C3A32),
                accent: .dynamic(light: 0x1E6E47, dark: 0x4CC08A),
                accentFg: .dynamic(light: 0xFFFFFF, dark: 0x0C1510),
                accentInk: .dynamic(light: 0x1E6E47, dark: 0x4CC08A),
                hot: .dynamic(light: 0xD9482B, dark: 0xFF7A5C),
                good: .dynamic(light: 0x1E6E47, dark: 0x4CC08A),
                paper: .dynamic(light: 0xFBFAF4, dark: 0x1D2821),
                tint: .dynamic(light: 0xE3EEE6, dark: 0x1F3328)
            )
        }
    }
}

// Usage: .environment(\.bigShift, .forBrand(.orange)) at the app root,
// then @Environment(\.bigShift) var colors; Text("Hi").foregroundStyle(colors.ink)
private struct BigShiftKey: EnvironmentKey { static let defaultValue = BigShiftColors.forBrand(.orange) }
public extension EnvironmentValues {
    var bigShift: BigShiftColors {
        get { self[BigShiftKey.self] }
        set { self[BigShiftKey.self] = newValue }
    }
}

extension Color {
    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }
}
extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
