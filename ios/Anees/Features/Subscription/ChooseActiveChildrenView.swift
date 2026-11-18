import SwiftUI

/// Which children stay active when the family has more than the plan allows.
///
/// The limit, the 30-day rule and whether a change is allowed now all come
/// from `GET /subscription`; the server enforces them again on save. No child
/// is ever deleted here — a child left out is paused, and their library,
/// achievements and dashboard stay as they were.
struct ChooseActiveChildrenView: View {
    @ObservedObject var model: SubscriptionViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<String> = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: AppSpacing.lg) {
                if let notice = model.notice {
                    NoticeBanner(notice: notice)
                }
                switch model.state {
                case .loaded(let state):
                    content(state)
                case .failed(let failure):
                    ActivityError(failure: failure) { Task { await model.loadOverview() } }
                default:
                    ActivityLoading(message: "نجهّز قائمة أطفالك…")
                }
            }
            .padding(AppSpacing.screenMargin)
        }
        .background(AppColors.background)
        .navigationTitle("الأطفال النشطون")
        .navigationBarTitleDisplayModeInline()
        // Seeded from the server's answer whenever it arrives — on a direct
        // open the screen appears before the state has loaded.
        .onAppear { seedSelection() }
        .onChange(of: model.state.value) { _, _ in seedSelection() }
    }

    @ViewBuilder
    private func content(_ state: SubscriptionState) -> some View {
        if !state.choiceNeeded {
            ActivityEmpty(
                symbol: "🦉",
                title: "كل أطفالك نشطون",
                message: "الأطفال النشطون في خطتك: \(SubscriptionCopy.childrenLimit(state.maxActiveChildren)). لا حاجة للاختيار."
            )
        } else {
            explanation(state)

            VStack(spacing: AppSpacing.sm) {
                ForEach(state.children) { child in
                    ChildChoiceRow(
                        child: child,
                        isSelected: selection.contains(child.id),
                        isEnabled: state.canSwitchActive
                            && (selection.contains(child.id) || selection.count < state.maxActiveChildren)
                    ) {
                        toggle(child.id, limit: state.maxActiveChildren)
                    }
                }
            }

            Text("\(selection.count.arabicCount) من \(state.maxActiveChildren.arabicCount) مختار".bidiIsolated)
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
                .frame(maxWidth: .infinity)

            Button {
                Task {
                    if await model.saveActiveChildren(Array(selection)) { dismiss() }
                }
            } label: {
                SubmitLabel(title: "حفظ الاختيار", isLoading: model.isSavingChildren)
            }
            .buttonStyle(.appPrimary(isEnabled: canSave(state)))
            .disabled(!canSave(state))
        }
    }

    private func explanation(_ state: SubscriptionState) -> some View {
        VStack(alignment: .leading, spacing: AppSpacing.sm) {
            Text("الأطفال النشطون في خطتك \(state.displayName): \(SubscriptionCopy.childrenLimit(state.maxActiveChildren)) في الوقت نفسه.")
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.ink)
                .arabicText()
            Text("الطفل غير المختار يبقى في القائمة مع كتبه وإنجازاته ولوحة تقدّمه، لكن أنشطته تتوقف حتى يُختار من جديد.")
                .font(AppTypography.caption)
                .foregroundStyle(AppColors.inkSoft)
                .arabicText()
            if !state.canSwitchActive, let next = state.nextSwitchAllowedAt {
                FormBanner(message: "يمكن تغيير الاختيار مرة كل \(state.activeSwitchDays.arabicDays). التغيير التالي متاح في \(next.arabicLongDate).", kind: .info)
            } else {
                Text("يمكن تغيير الاختيار مرة كل \(state.activeSwitchDays.arabicDays)، إلا بعد تغيير الخطة.")
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.inkSoft)
            }
        }
    }

    private func seedSelection() {
        if let state = model.state.value, selection.isEmpty {
            selection = Set(state.children.filter(\.active).map(\.id))
        }
    }

    private func toggle(_ id: String, limit: Int) {
        if selection.contains(id) {
            selection.remove(id)
        } else if selection.count < limit {
            selection.insert(id)
        }
    }

    private func canSave(_ state: SubscriptionState) -> Bool {
        let current = Set(state.children.filter(\.active).map(\.id))
        return state.canSwitchActive
            && !selection.isEmpty
            && selection.count <= state.maxActiveChildren
            && selection != current
            && !model.isSavingChildren
    }
}

private struct ChildChoiceRow: View {
    let child: ChildPlanState
    let isSelected: Bool
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: AppSpacing.md) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(AppTypography.icon(.medium))
                    .foregroundStyle(isSelected ? AppColors.teal : AppColors.inkFaint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: AppSpacing.xs) {
                    Text(child.name)
                        .font(AppTypography.bodyEmphasis)
                        .foregroundStyle(AppColors.ink)
                    Text(child.active ? "نشط الآن" : SubscriptionCopy.pausedReason(child.pausedReason))
                        .font(AppTypography.caption)
                        .foregroundStyle(AppColors.inkSoft)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: AppSpacing.minTouchTarget, alignment: .leading)
            .appCard(padding: AppSpacing.md)
            .opacity(isEnabled || isSelected ? 1 : 0.6)
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled && !isSelected)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}
