#if os(macOS)
import AppKit
import SwiftUI

enum CobaltTheme {
    private static func adaptive(_ light: Int, _ dark: Int, darkAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let rgb = isDark ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255,
                           alpha: isDark ? darkAlpha : 1)
        })
    }

    static let cobalt = adaptive(0x1A73E8, 0x4285F4)
    static let info = adaptive(0x1A73E8, 0x8AB4F8)
    static let onCobalt = adaptive(0xFFFFFF, 0x071426)
    static let tintSurface = adaptive(0xE8F0FE, 0x4285F4, darkAlpha: 0.16)
    static let canvas = adaptive(0xF6F8FC, 0x17191D)
    static let card = adaptive(0xFFFFFF, 0x22252A)
    static let border = adaptive(0xDADCE0, 0x41454B)
    static let ready = adaptive(0x1E8E3E, 0x81C995)
    static let warning = adaptive(0xF9AB00, 0xFDD663)
    static let warningText = adaptive(0x855400, 0xFDD663)
    static let error = adaptive(0xD93025, 0xF28B82)
    static let highlight = adaptive(0x8AB4F8, 0x8AB4F8)
    static let actionText = adaptive(0x1557B0, 0x8AB4F8)
}

struct CobaltCard: ViewModifier {
    @Environment(\.displayScale) private var scale
    var padding: CGFloat = 16

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        content.padding(padding).background(
            shape.fill(CobaltTheme.card)
                .shadow(color: .black.opacity(0.07), radius: 3, y: 1)
                .overlay(shape.strokeBorder(CobaltTheme.border, lineWidth: 1 / scale))
        )
    }
}

struct CobaltStatusBadge: View {
    let title: String
    let symbol: String
    let color: Color

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: symbol).foregroundStyle(color)
        }
        .labelStyle(.titleAndIcon)
        .font(.caption.weight(.semibold))
        .foregroundStyle(Color.primary)
        .padding(.horizontal, 9).padding(.vertical, 4)
        .background(color.opacity(0.12), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.32), lineWidth: 0.5))
    }
}

struct CobaltPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline)
            .padding(.horizontal, 18).padding(.vertical, 9)
            .foregroundStyle(CobaltTheme.onCobalt)
            .background(CobaltTheme.cobalt, in: RoundedRectangle(cornerRadius: 9))
            .brightness(configuration.isPressed ? -0.1 : 0)
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
    }
}

struct CobaltSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.fontWeight(.medium)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .foregroundStyle(CobaltTheme.actionText)
            .background(configuration.isPressed ? CobaltTheme.highlight.opacity(0.35) : CobaltTheme.tintSurface,
                        in: RoundedRectangle(cornerRadius: 9))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
    }
}
#endif
