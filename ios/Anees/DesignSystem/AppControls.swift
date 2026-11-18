import SwiftUI

// MARK: - Section header

/// A titled section divider, optionally with a trailing action.
struct SectionHeader: View {
    let title: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack {
            Text(title)
                .font(AppTypography.headline)
                .foregroundStyle(AppColors.ink)

            Spacer(minLength: 0)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(AppTypography.callout)
                    .foregroundStyle(AppColors.teal)
            }
        }
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Text field

/// The Anees form field: white, rounded, with a leading glyph.
///
/// The icon sits at the **leading** edge, which is the right edge in Arabic —
/// the same side the child starts reading from. `HStack` resolves this per
/// layout direction, so no mirrored variant is needed.
struct AppTextField: View {
    let placeholder: String
    let icon: String
    @Binding var text: String
    var isSecure: Bool = false
    var kind: Kind = .plain
    var errorMessage: String?

    /// What the field collects, which decides its keyboard and autofill.
    ///
    /// This is not cosmetic. An unconfigured `TextField` capitalises the first
    /// letter, so typing the demo address produced "Sara@anees.app" — wrong on
    /// any backend that compares case-sensitively, and wrong-looking on every
    /// one. Autocorrect also underlines addresses as misspellings and can
    /// rewrite them outright.
    enum Kind {
        case plain
        case email
        case password
        /// Registration and reset, where iOS offers a generated strong password
        /// rather than filling the existing one.
        case newPassword
        case personName
        /// A word typed to confirm something irreversible ("حذف"): never
        /// autocorrected into a different word.
        case confirmationWord
    }

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.xs) {
            HStack(spacing: AppSpacing.sm) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(AppColors.inkFaint)
                    .frame(width: 24)

                Group {
                    if isSecure {
                        SecureField(placeholder, text: $text)
                    } else {
                        TextField(placeholder, text: $text)
                    }
                }
                .font(AppTypography.body)
                .foregroundStyle(AppColors.ink)
                .textFieldStyle(.plain)
                .inputBehaviour(kind)
            }
            .padding(.horizontal, AppSpacing.md)
            // Grows with Dynamic Type rather than clipping the field's text.
            .frame(minHeight: AppSpacing.minTouchTarget)
            .padding(.vertical, AppSpacing.xs)
            .background(
                RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                    .fill(AppColors.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                    .strokeBorder(
                        errorMessage == nil ? AppColors.border : AppColors.error,
                        lineWidth: 1.5
                    )
            )

            if let errorMessage {
                Text(errorMessage)
                    .font(AppTypography.caption)
                    .foregroundStyle(AppColors.error)
            }
        }
    }
}

private extension View {
    /// Keyboard, capitalisation, and autofill for a field's content type.
    ///
    /// `#if os(iOS)` because `scripts/typecheck-ios.sh` compiles against the
    /// macOS SDK, where none of these modifiers exist — see the same guard on
    /// `pagedStyle()` in OnboardingView.
    @ViewBuilder
    func inputBehaviour(_ kind: AppTextField.Kind) -> some View {
        #if os(iOS)
        switch kind {
        case .plain:
            self
        case .email:
            self.textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
        case .password:
            self.textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.password)
        case .newPassword:
            self.textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textContentType(.newPassword)
        case .personName:
            self.textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .textContentType(.name)
        case .confirmationWord:
            self.textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        #else
        self
        #endif
    }
}

// MARK: - Chip

/// A filter or category pill — "كل القصص", "تعليمية", "قصص قصيرة".
struct AppChip: View {
    let title: String
    let isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(AppTypography.callout)
                .foregroundStyle(isSelected ? AppColors.onBrand : AppColors.inkSoft)
                .padding(.horizontal, AppSpacing.md)
                .padding(.vertical, AppSpacing.sm)
                .background(
                    Capsule().fill(isSelected ? AppColors.coral : AppColors.surface)
                )
                .overlay(
                    Capsule().strokeBorder(
                        isSelected ? Color.clear : AppColors.border,
                        lineWidth: 1.5
                    )
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Badge

/// A small status pill — level, "قريبًا", counts.
struct AppBadge: View {
    let text: String
    var tint: Color = AppColors.teal
    var fill: Color = AppColors.tealSoft

    var body: some View {
        Text(text)
            .font(AppTypography.caption)
            .foregroundStyle(tint)
            .padding(.horizontal, AppSpacing.sm)
            .padding(.vertical, AppSpacing.xs)
            .background(Capsule().fill(fill))
    }
}

// MARK: - Answer option

/// One multiple-choice row in لعبة الكلمات and the reading comprehension quiz.
///
/// A wrong answer is shown in amber, never red — see the note on
/// `AppColors.error`. Getting it wrong is part of learning, and the palette
/// refuses to treat it as a failure state.
struct AnswerOption: View {
    enum State {
        case idle
        case selected
        case correct
        case incorrect
    }

    let text: String
    let state: State
    var isDisabled: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(AppTypography.bodyEmphasis)
                .foregroundStyle(foreground)
                .frame(maxWidth: .infinity)
                .frame(minHeight: AppSpacing.minTouchTarget)
                .padding(.vertical, AppSpacing.xs)
                .background(
                    RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                        .fill(background)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                        .strokeBorder(border, lineWidth: 1.5)
                )
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(Text(text))
        .accessibilityValue(Text(accessibilityValue))
    }

    private var foreground: Color {
        switch state {
        case .idle: return AppColors.ink
        case .selected, .correct, .incorrect: return AppColors.onBrand
        }
    }

    private var background: Color {
        switch state {
        case .idle: return AppColors.surface
        case .selected: return AppColors.coral
        case .correct: return AppColors.success
        case .incorrect: return AppColors.warning
        }
    }

    private var border: Color {
        state == .idle ? AppColors.border : .clear
    }

    private var accessibilityValue: String {
        switch state {
        case .idle: return ""
        case .selected: return "مختار"
        case .correct: return "إجابة صحيحة"
        case .incorrect: return "حاول مرة أخرى"
        }
    }
}

// MARK: - Tab bar

/// The root destinations.
enum AppTab: String, CaseIterable, Identifiable {
    case home
    case library
    case achievements
    case parent
    /// لوحة التقدم — one screen for the child and, behind a gate, the parent.
    case dashboard

    var id: String { rawValue }

    /// What the tab bar shows.
    ///
    /// إنجازاتي and the older لوحة الأهل are built and their screens still
    /// work — they are simply not offered here. Kept as cases rather than
    /// deleted so `HomeView`'s switch stays exhaustive and nothing else has to
    /// change to put them back.
    static var visible: [AppTab] { [.home, .library, .dashboard] }

    var title: String {
        switch self {
        case .home: return "الرئيسية"
        case .library: return "مكتبتي"
        case .achievements: return "إنجازاتي"
        case .parent: return "لوحة الأهل"
        case .dashboard: return "لوحة التقدم"
        }
    }

    var icon: String {
        switch self {
        case .home: return AppIcons.home
        case .library: return AppIcons.library
        case .achievements: return AppIcons.achievements
        case .parent: return AppIcons.parentDashboard
        case .dashboard: return AppIcons.progress
        }
    }
}

/// A single tab button. The selected tab gets a soft coral pill behind it so the
/// active destination is legible at a glance, including to a child who is not
/// yet reading the labels.
struct AppTabItem: View {
    let tab: AppTab
    let isSelected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: AppSpacing.xs) {
                Image(systemName: tab.icon)
                    .font(.system(size: 20, weight: .semibold))
                Text(tab.title)
                    .font(AppTypography.caption)
            }
            .foregroundStyle(isSelected ? AppColors.coral : AppColors.inkSoft)
            .frame(maxWidth: .infinity)
            .padding(.vertical, AppSpacing.sm)
            .background(
                RoundedRectangle(cornerRadius: AppCornerRadius.button, style: .continuous)
                    .fill(isSelected ? AppColors.coralSoft : .clear)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(tab.title))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// The bottom navigation bar.
struct AppTabBar: View {
    @Binding var selection: AppTab

    var body: some View {
        HStack(spacing: AppSpacing.xs) {
            ForEach(AppTab.visible) { tab in
                AppTabItem(tab: tab, isSelected: tab == selection) {
                    selection = tab
                }
            }
        }
        .padding(.horizontal, AppSpacing.sm)
        .padding(.vertical, AppSpacing.xs)
        .background(
            AppColors.surface
                .appShadow(.medium)
                .ignoresSafeArea(edges: .bottom)
        )
    }
}
