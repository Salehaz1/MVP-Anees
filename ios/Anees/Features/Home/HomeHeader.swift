import SwiftUI

/// The band across the top of the home screen: the Anees wordmark and owl on
/// one side, the child on the other.
///
/// The teal runs up behind the status bar and ends in a wave rather than a
/// straight edge — the same wave the brand uses under its logo. Everything
/// beneath it stays cream.
struct HomeHeader: View {
    let child: Child
    /// The wordmark on the home tab; a screen title on any other tab that
    /// wears the same header.
    var title: String = "أنيس"
    let onSwitchChild: () -> Void

    /// How far the wave hangs below the row of content.
    private static let waveDepth: CGFloat = 30

    /// Roughly how tall the header draws at default text size. The home screen
    /// uses it to decide how large the orbit can be before the progress card
    /// is pushed off the bottom; it is a budget, not a layout constraint.
    static let approximateHeight: CGFloat = 96

    var body: some View {
        HStack(spacing: AppSpacing.sm) {
            AneesOwl()
                .frame(width: 34, height: 38)
                .padding(AppSpacing.xs)
                .background(Circle().fill(AppColors.mint))
                .accessibilityHidden(true)

            Text(title)
                .font(AppTypography.title)
                .foregroundStyle(AppColors.onBrand)
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Spacer(minLength: AppSpacing.sm)

            ChildChip(child: child, action: onSwitchChild)
        }
        .padding(.horizontal, AppSpacing.screenMargin)
        .padding(.top, AppSpacing.xs)
        .padding(.bottom, Self.waveDepth + AppSpacing.sm)
        .background(alignment: .top) { waves }
    }

    /// Two waves, the lighter one showing beneath the darker.
    private var waves: some View {
        ZStack {
            HeaderWave(depth: Self.waveDepth, sway: 1.25)
                .fill(AppColors.turquoise)
                .offset(y: AppSpacing.sm)

            HeaderWave(depth: Self.waveDepth, sway: 1)
                .fill(AppColors.tealDeep)
        }
        .ignoresSafeArea(edges: .top)
        .accessibilityHidden(true)
    }
}

// MARK: - Child chip

/// Who is learning, and what they have earned. Tapping it switches child.
///
/// The home screen always had a way back to the child picker — it was the
/// avatar beside the greeting. It is the same button, now carrying the name
/// and the points as well, which the old screen showed nowhere.
struct ChildChip: View {
    let child: Child
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: AppSpacing.sm) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(child.name)
                        .font(AppTypography.caption.weight(.semibold))
                        .foregroundStyle(AppColors.ink)
                        .lineLimit(1)

                    HStack(spacing: AppSpacing.xs) {
                        Image(systemName: AppIcons.star)
                            .font(AppTypography.icon(.small))
                            .foregroundStyle(AppColors.amber)
                        Text(child.points.arabicCount)
                            .font(AppTypography.caption.weight(.bold))
                            .foregroundStyle(AppColors.ink)
                    }
                }

                AvatarView(avatar: child.avatar, size: 40)
            }
            .padding(.leading, AppSpacing.md)
            .padding(.trailing, AppSpacing.xs)
            .padding(.vertical, AppSpacing.xs)
            .frame(minHeight: 48)
            .background(Capsule().fill(AppColors.surface))
            .appShadow(.soft)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(child.name)، \(child.points.arabicPoints)"))
        .accessibilityHint(Text("تبديل الطفل"))
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Wave

/// A filled band whose bottom edge is one slow S-curve.
struct HeaderWave: Shape {
    /// Height of the band the curve moves within.
    var depth: CGFloat
    /// How hard the curve swings. Two waves with different sway cross each
    /// other instead of running in parallel, which is what makes the lighter
    /// one read as a second wave rather than as an outline.
    var sway: CGFloat

    func path(in rect: CGRect) -> Path {
        let shelf = rect.maxY - depth
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: shelf + depth * 0.3))
        path.addCurve(
            to: CGPoint(x: rect.minX, y: shelf + depth * 0.5),
            control1: CGPoint(x: rect.minX + rect.width * 0.66, y: shelf - depth * 0.8 * sway),
            control2: CGPoint(x: rect.minX + rect.width * 0.34, y: rect.maxY + depth * 0.8 * sway)
        )
        path.closeSubpath()
        return path
    }
}

#Preview {
    VStack(spacing: 0) {
        HomeHeader(
            child: Child(
                id: "c", parentId: "p", name: "ليان", age: 8,
                avatar: .cat, level: .intermediate, points: 320
            ),
            onSwitchChild: {}
        )
        Spacer()
    }
    .background(AppColors.background)
    .aneesRightToLeft()
}
