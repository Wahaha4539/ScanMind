import SwiftUI

/// ScanMind 视觉设计令牌集合。
///
/// 统一管理颜色、字号、间距和圆角等基础样式，避免页面直接散落魔法数字。
/// 这些值只描述 UI 外观，不包含业务状态或持久化副作用。
enum DesignTokens {
    enum ColorToken {
        static let accent = Color.accentColor
        static let pageBackground = Color(.systemGroupedBackground)
        static let cardBackground = Color(.secondarySystemGroupedBackground)
        static let primaryText = Color.primary
        static let secondaryText = Color.secondary
    }

    enum FontToken {
        static let largeTitle = Font.largeTitle.bold()
        static let title = Font.title2.bold()
        static let headline = Font.headline
        static let body = Font.body
        static let caption = Font.caption
    }

    enum Spacing {
        static let xxSmall: CGFloat = 4
        static let xSmall: CGFloat = 8
        static let small: CGFloat = 12
        static let medium: CGFloat = 16
        static let large: CGFloat = 24
        static let xLarge: CGFloat = 32
    }

    enum CornerRadius {
        static let small: CGFloat = 8
        static let medium: CGFloat = 12
        static let large: CGFloat = 20
    }
}