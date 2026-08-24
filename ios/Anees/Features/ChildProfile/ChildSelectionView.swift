import SwiftUI

/// "من يتعلم اليوم؟" — shown when a parent has more than one child, and after
/// switching profiles.
struct ChildSelectionView: View {
    @EnvironmentObject private var session: AppSession
    @State private var isAddingChild = false

    private let columns = [
        GridItem(.flexible(), spacing: AppSpacing.md),
        GridItem(.flexible(), spacing: AppSpacing.md)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    Text("من يتعلم اليوم؟")
                        .font(AppTypography.title)
                        .foregroundStyle(AppColors.ink)
                    if let parent = session.parent {
                        Text("حساب \(parent.name)")
                            .font(AppTypography.callout)
                            .foregroundStyle(AppColors.inkSoft)
                    }
                }
                .padding(.top, AppSpacing.lg)

                LazyVGrid(columns: columns, spacing: AppSpacing.md) {
                    ForEach(session.children) { child in
                        Button {
                            session.select(child)
                        } label: {
                            ChildCard(child: child)
                        }
                        .buttonStyle(.plain)
                    }

                    Button { isAddingChild = true } label: {
                        AddChildCard()
                    }
                    .buttonStyle(.plain)
                }

                Button("تسجيل الخروج") {
                    Task { await session.signOut() }
                }
                .buttonStyle(.appTertiary)
                .padding(.top, AppSpacing.md)
            }
            .padding(AppSpacing.screenMargin)
        }
        .background(AppColors.background)
        .sheet(isPresented: $isAddingChild) {
            CreateChildProfileView(session: session, isFirstChild: false)
                .environmentObject(session)
        }
    }
}

private struct ChildCard: View {
    let child: Child

    var body: some View {
        VStack(spacing: AppSpacing.sm) {
            AvatarView(avatar: child.avatar, size: 80)

            Text(child.name)
                .font(AppTypography.headline)
                .foregroundStyle(AppColors.ink)

            Text(child.summary)
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkSoft)
                .multilineTextAlignment(.center)

            if child.streakDays > 0 {
                AppBadge(
                    text: "\(child.streakDays.arabicCount) أيام 🔥",
                    tint: AppColors.warning,
                    fill: AppColors.warningSoft
                )
            }
        }
        .frame(maxWidth: .infinity)
        .padding(AppSpacing.md)
        .appCard(padding: AppSpacing.md, shadow: .medium)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(child.name)، \(child.summary)"))
    }
}

private struct AddChildCard: View {
    var body: some View {
        VStack(spacing: AppSpacing.sm) {
            Image(systemName: "plus")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(AppColors.coral)
                .frame(width: 80, height: 80)
                .background(Circle().fill(AppColors.coralSoft))

            Text("إضافة طفل")
                .font(AppTypography.headline)
                .foregroundStyle(AppColors.ink)
        }
        .frame(maxWidth: .infinity)
        .padding(AppSpacing.md)
        .frame(minHeight: 180)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.lg, style: .continuous)
                .strokeBorder(AppColors.border, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
        )
        .accessibilityLabel(Text("إضافة طفل جديد"))
    }
}
