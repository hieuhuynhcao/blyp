import SwiftUI

/// The colors of the floating button. The rest of the app keeps `Theme.accent`.
enum FloatingButtonStyle: String, CaseIterable, Identifiable {
    case blyp, coral, ultraviolet, sunset, lagoon, mint, citrus

    var id: String { rawValue }

    /// The style `steps` to the right, staying in the row.
    func next(_ steps: Int) -> Self {
        let all = Self.allCases
        return all[min(max(all.firstIndex(of: self)! + steps, 0), all.count - 1)]
    }

    var displayName: String {
        switch self {
        case .blyp: tr("Blyp Purple")
        case .coral: tr("Coral")
        case .ultraviolet: tr("Ultraviolet")
        case .sunset: tr("Sunset")
        case .lagoon: tr("Lagoon")
        case .mint: tr("Mint")
        case .citrus: tr("Citrus")
        }
    }

    /// From the top left to the bottom right.
    var colors: [Color] {
        switch self {
        case .blyp: [Theme.accent]
        case .coral: Self.colors(0x015C88, 0x02C4A1, 0x91E0F7, 0xF0C0FD)
        case .ultraviolet: Self.colors(0x1C023E, 0x6307AD, 0x8327EA, 0xE551C2)
        case .sunset: Self.colors(0x14002E, 0x5A189A, 0xFF6D00, 0xFFD60A)
        case .lagoon: Self.colors(0x03045E, 0x0077B6, 0x00B4D8, 0xCAF0F8)
        case .mint: Self.colors(0x024516, 0x06D4CB, 0xD1E77D, 0xF6CCE9)
        case .citrus: Self.colors(0x2B3378, 0x0278C2, 0xF0FEA6, 0xFFED03)
        }
    }

    private static func colors(_ values: Int...) -> [Color] {
        values.map { Color(red: Double($0 >> 16) / 255, green: Double($0 >> 8 & 0xFF) / 255, blue: Double($0 & 0xFF) / 255) }
    }
}

/// The floating button as it looks, also in Settings.
struct FloatingButtonFace: View {
    let style: FloatingButtonStyle
    var isHovering = false
    /// Tests look at what is below the letter.
    var showsMark = true

    var body: some View {
        Image(nsImage: BrandIcon.templateImage)
            .resizable()
            .scaledToFit()
            .frame(width: 16, height: 16)
            .foregroundStyle(.white)
            .opacity(showsMark ? 1 : 0)
            .frame(width: Theme.Popup.iconSize, height: Theme.Popup.iconSize)
            .background { fill.clipShape(.circle).brightness(isHovering ? 0.08 : 0) }
            .overlay { Circle().strokeBorder(.white, lineWidth: 1.5) }
            .contentShape(.circle)
    }

    @ViewBuilder
    private var fill: some View {
        let colors = style.colors
        if colors.count == 1 { colors[0] } else {
            LinearGradient(stops: zip(colors, [0, 0.4, 0.72, 1]).map { .init(color: $0, location: $1) },
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                // The first color, the darkest, behind the white letter.
                .overlay {
                    RadialGradient(stops: [.init(color: colors[0].opacity(0.7), location: 0), .init(color: colors[0].opacity(0.7), location: 0.6),
                                           .init(color: colors[0].opacity(0), location: 0.95)],
                                   center: .center, startRadius: 0, endRadius: Theme.Popup.iconSize / 2)
                }
        }
    }
}
