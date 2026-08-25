import SwiftUI

/// A form-level message: a server error, or an informational note.
///
/// Errors here are genuine failures — network, rejected credentials — so unlike a
/// wrong answer in a lesson, red is correct.
struct FormBanner: View {
    enum Kind {
        case error
        case info
        case success

        var tint: Color {
            switch self {
            case .error: return AppColors.error
            case .info: return AppColors.teal
            case .success: return AppColors.success
            }
        }

        var fill: Color {
            switch self {
            case .error: return AppColors.errorSoft
            case .info: return AppColors.tealSoft
            case .success: return AppColors.successSoft
            }
        }

        var icon: String {
            switch self {
            case .error: return "exclamationmark.circle.fill"
            case .info: return "info.circle.fill"
            case .success: return AppIcons.correct
            }
        }
    }

    let message: String
    let kind: Kind

    var body: some View {
        HStack(alignment: .top, spacing: AppSpacing.sm) {
            Image(systemName: kind.icon)
                .foregroundStyle(kind.tint)
            Text(message)
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(AppSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: AppCornerRadius.md, style: .continuous)
                .fill(kind.fill)
        )
        .accessibilityElement(children: .combine)
    }
}

/// Button label that swaps in a spinner while a request is in flight.
///
/// The title stays laid out underneath at zero opacity so the button does not
/// change width mid-request, which would shift everything around it.
struct SubmitLabel: View {
    let title: String
    let isLoading: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Text(title).opacity(isLoading ? 0 : 1)
            if isLoading {
                ProgressView().tint(AppColors.onBrand)
            }
        }
        .appAnimation(.easeInOut(duration: 0.15), value: isLoading, reduceMotion: reduceMotion)
        .accessibilityLabel(Text(isLoading ? "جارٍ المعالجة" : title))
    }
}

/// "أو" between primary and alternate sign-in.
struct OrDivider: View {
    var body: some View {
        HStack(spacing: AppSpacing.md) {
            line
            Text("أو")
                .font(AppTypography.callout)
                .foregroundStyle(AppColors.inkSoft)
            line
        }
        .accessibilityHidden(true)
    }

    private var line: some View {
        Rectangle()
            .fill(AppColors.border)
            .frame(height: 1)
    }
}

/// Sheet header with a dismiss control.
///
/// Uses `AppIcons.close` rather than a directional chevron: this dismisses a modal
/// rather than navigating back, so there is no direction to mirror.
struct SheetHeader: View {
    let title: String
    let subtitle: String?
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: AppSpacing.md) {
            HStack {
                Button(action: onDismiss) {
                    Image(systemName: AppIcons.close)
                }
                .buttonStyle(.appIcon(tint: AppColors.inkSoft))
                .accessibilityLabel(Text("إغلاق"))

                Spacer()
            }

            VStack(alignment: .leading, spacing: AppSpacing.xs) {
                Text(title)
                    .font(AppTypography.title)
                    .foregroundStyle(AppColors.ink)
                if let subtitle {
                    Text(subtitle)
                        .font(AppTypography.callout)
                        .foregroundStyle(AppColors.inkSoft)
                }
            }
        }
    }
}
