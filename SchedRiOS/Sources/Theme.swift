import SwiftUI

enum Theme {
    static let palette: [Color] = [
        Color(red: 0.30, green: 0.51, blue: 0.92),
        Color(red: 0.94, green: 0.48, blue: 0.36),
        Color(red: 0.42, green: 0.72, blue: 0.55),
        Color(red: 0.62, green: 0.47, blue: 0.86),
        Color(red: 0.92, green: 0.68, blue: 0.26),
        Color(red: 0.34, green: 0.68, blue: 0.78),
        Color(red: 0.85, green: 0.42, blue: 0.60),
        Color(red: 0.48, green: 0.60, blue: 0.38),
        Color(red: 0.72, green: 0.56, blue: 0.42),
        Color(red: 0.40, green: 0.45, blue: 0.75)
    ]

    /// 同名课程颜色稳定：按字符 unicode 求和取模
    static func color(for name: String) -> Color {
        let sum = name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[sum % palette.count]
    }

    static let cardRadius: CGFloat = 12
    static let pagePadding: CGFloat = 16
}

extension View {
    func softCard(_ color: Color = Color(.secondarySystemBackground), radius: CGFloat = Theme.cardRadius) -> some View {
        self
            .padding(12)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(color))
    }
}
