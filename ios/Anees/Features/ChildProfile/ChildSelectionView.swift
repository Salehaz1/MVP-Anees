import SwiftUI

/// "من يتعلم اليوم؟" — shown when a parent has more than one child, and after
/// switching profiles.
struct ChildSelectionView: View {
    @EnvironmentObject private var session: AppSession
    @State private var isAddingChild = false
    @State private var isChoosingActive = false
    @State private var isDeletingAccount = false
    @EnvironmentObject private var entitlements: EntitlementStore
    @EnvironmentObject private var store: StoreService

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
                        Text("حساب \(parent.name.bidiIsolated)")
                            .font(AppTypography.callout)
                            .foregroundStyle(AppColors.inkSoft)
                    }
                }
                .padding(.top, AppSpacing.lg)

                LazyVGrid(columns: columns, spacing: AppSpacing.md) {
                    ForEach(session.children) { child in
                        // A paused child still goes in: their library and
                        // dashboard stay open, and each activity shows the
                        // locked screen.
                        Button {
                            session.select(child)
                        } label: {
                            ChildCard(child: child, isPaused: !entitlements.isChildActive(child.id))
                        }
                        .buttonStyle(.plain)
                    }

                    Button { isAddingChild = true } label: {
                        AddChildCard()
                    }
                    .buttonStyle(.plain)
                }

                if session.children.contains(where: { !entitlements.isChildActive($0.id) }) {
                    VStack(spacing: AppSpacing.sm) {
                        Text("بعض الأطفال متوقفون لأن خطتك اكتملت. يستطيع وليّ الأمر اختيار الأطفال النشطين.")
                            .font(AppTypography.callout)
                            .foregroundStyle(AppColors.inkSoft)
                            .multilineTextAlignment(.center)
                        Button {
                            isChoosingActive = true
                        } label: {
                            Label("لوليّ الأمر", systemImage: AppIcons.lock)
                        }
                        .buttonStyle(.appSecondary)
                    }
                    .padding(.top, AppSpacing.sm)
                }

                Button("تسجيل الخروج") {
                    Task { await session.signOut() }
                }
                .buttonStyle(.appTertiary)
                .padding(.top, AppSpacing.md)

                // Behind the parent gate, like every account control.
                Button {
                    isDeletingAccount = true
                } label: {
                    Label("حذف الحساب", systemImage: AppIcons.lock)
                        .font(AppTypography.callout)
                        .foregroundStyle(AppColors.inkSoft)
                        .frame(maxWidth: .infinity, minHeight: AppSpacing.minTouchTarget)
                }
                .buttonStyle(.plain)
            }
            .padding(AppSpacing.screenMargin)
        }
        .background(AppColors.background)
        .sheet(isPresented: $isAddingChild) {
            CreateChildProfileView(session: session, isFirstChild: false)
                .environmentObject(session)
                .environmentObject(entitlements)
        }
        .sheet(isPresented: $isChoosingActive, onDismiss: {
            Task { await entitlements.refresh() }
        }) {
            ParentGatedSheet {
                SubscriptionFlowView(api: session.api, store: store, start: .activeChildren,
                                     account: session.accountDeletionContext(store: store))
            }
        }
        .sheet(isPresented: $isDeletingAccount) {
            ParentGatedSheet {
                SubscriptionFlowView(api: session.api, store: store, start: .deleteAccount,
                                     account: session.accountDeletionContext(store: store))
            }
        }
        .task { await entitlements.refresh() }
    }
}

private struct ChildCard: View {
    let child: Child
    var isPaused = false

    var body: some View {
        VStack(spacing: AppSpacing.sm) {
            AvatarView(avatar: child.avatar, size: 80)
                .opacity(isPaused ? 0.55 : 1)
                .overlay(alignment: .bottomTrailing) {
                    if isPaused {
                        Image(systemName: AppIcons.lock)
                            .font(AppTypography.icon(.small))
                            .foregroundStyle(AppColors.onBrand)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(AppColors.lockedAccent))
                            .overlay(Circle().strokeBorder(AppColors.surface, lineWidth: 2))
                            .accessibilityHidden(true)
                    }
                }

            Text(child.name)
                .font(AppTypography.headline)
                .foregroundStyle(AppColors.ink)

            Text(child.summary)
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkSoft)
                .multilineTextAlignment(.center)

            if isPaused {
                AppBadge(text: "متوقف", tint: AppColors.lockedAccent, fill: AppColors.lockedFill)
            } else if child.streakDays > 0 {
                AppBadge(
                    text: "\(child.streakDays.arabicDays) 🔥",
                    tint: AppColors.warning,
                    fill: AppColors.warningSoft
                )
            }
        }
        .frame(maxWidth: .infinity)
        .padding(AppSpacing.md)
        .appCard(padding: AppSpacing.md, shadow: .medium)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(isPaused ? "\(child.name)، متوقف" : "\(child.name)، \(child.summary)"))
    }
}

private struct AddChildCard: View {
    var body: some View {
        VStack(spacing: AppSpacing.sm) {
            Image(systemName: "plus")
                .font(AppTypography.icon(.feature))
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
