import SwiftUI

/// A child's profile avatar.
///
/// Currently rendered as a glyph on a brand-tinted circle. The approved mockups
/// show custom illustrated characters; when those assets arrive, only
/// `AvatarView` changes — `Avatar` is a storage key and the rest of the app is
/// already written against it.
enum Avatar: String, CaseIterable, Codable, Identifiable, Sendable {
    case owl
    case cat
    case rabbit
    case lion
    case fox
    case panda
    case bear
    case penguin

    var id: String { rawValue }

    /// Placeholder art. Replaced by illustrations, not extended — resist adding
    /// more emoji cases in place of real assets.
    var symbol: String {
        switch self {
        case .owl: return "🦉"
        case .cat: return "🐱"
        case .rabbit: return "🐰"
        case .lion: return "🦁"
        case .fox: return "🦊"
        case .panda: return "🐼"
        case .bear: return "🐻"
        case .penguin: return "🐧"
        }
    }

    var name: String {
        switch self {
        case .owl: return "بومة"
        case .cat: return "قطة"
        case .rabbit: return "أرنب"
        case .lion: return "أسد"
        case .fox: return "ثعلب"
        case .panda: return "باندا"
        case .bear: return "دب"
        case .penguin: return "بطريق"
        }
    }

    var tint: Color {
        switch self {
        case .owl: return AppColors.coralSoft
        case .cat: return AppColors.amberSoft
        case .rabbit: return AppColors.tealSoft
        case .lion: return AppColors.writingFill
        case .fox: return AppColors.handwritingFill
        case .panda: return AppColors.lockedFill
        case .bear: return AppColors.gameFill
        case .penguin: return AppColors.pronunciationFill
        }
    }
}

/// Renders an `Avatar` at a given diameter.
struct AvatarView: View {
    let avatar: Avatar
    var size: CGFloat = 64
    var isSelected: Bool = false

    var body: some View {
        Text(avatar.symbol)
            // Scales with the requested diameter rather than picking from the
            // emoji scale: this view is used at 48, 64, 80, and 120 points, and
            // a fixed size would either overflow the small circle or float in
            // the large one.
            .font(.system(size: size * 0.52))
            .frame(width: size, height: size)
            .background(Circle().fill(avatar.tint))
            .overlay(
                Circle().strokeBorder(
                    isSelected ? AppColors.coral : .clear,
                    lineWidth: 3
                )
            )
            .accessibilityLabel(Text(avatar.name))
            .accessibilityAddTraits(isSelected ? [.isImage, .isSelected] : .isImage)
    }
}
