import SwiftUI

/// Centralised SF Symbol names.
///
/// Symbols are referenced by string, so a typo fails silently at runtime as a
/// blank space rather than at compile time. Declaring every symbol here means a
/// wrong name breaks in one place instead of scattering across views, and it
/// keeps the icon vocabulary small and consistent.
///
/// Directional symbols (`back`, `next`) are declared in *semantic* terms and
/// resolve per layout direction — see `AppIcons.back` — so RTL is handled at the
/// source rather than at each call site.
enum AppIcons {

    // MARK: - Learning modules

    /// رفيق القراءة
    static let reading = "book.fill"
    /// مصحح الكتابة
    static let writing = "pencil.and.outline"
    /// محسن النطق
    static let pronunciation = "waveform"
    /// مقيم الخط
    static let handwriting = "hand.draw.fill"
    /// لعبة الكلمات
    static let game = "gamecontroller.fill"
    /// اصنع قصتك
    static let story = "sparkles"
    /// صديقي الصوتي — future module, shown as "قريبًا".
    static let voiceBuddy = "mic.circle.fill"

    // MARK: - Navigation

    static let home = "house.fill"
    static let library = "books.vertical.fill"
    static let achievements = "trophy.fill"
    static let progress = "chart.bar.fill"
    static let parentDashboard = "person.2.fill"
    static let settings = "gearshape.fill"

    // MARK: - Actions

    static let play = "play.fill"
    static let pause = "pause.fill"
    static let record = "mic.fill"
    static let camera = "camera.fill"
    static let listen = "speaker.wave.2.fill"
    static let retry = "arrow.clockwise"
    static let close = "xmark"
    static let check = "checkmark"
    static let star = "star.fill"
    static let streak = "flame.fill"
    static let lock = "lock.fill"

    // MARK: - Feedback states

    static let correct = "checkmark.circle.fill"
    static let tryAgain = "arrow.counterclockwise.circle.fill"
    static let celebration = "party.popper.fill"

    // MARK: - Directional
    //
    // In RTL, "forward" points left and "back" points right. Reading these from
    // the environment keeps every call site direction-agnostic.

    /// Symbol for moving *back* in a flow, correct for the current layout direction.
    static func back(_ direction: LayoutDirection) -> String {
        direction == .rightToLeft ? "chevron.right" : "chevron.left"
    }

    /// Symbol for moving *forward* in a flow, correct for the current layout direction.
    static func next(_ direction: LayoutDirection) -> String {
        direction == .rightToLeft ? "chevron.left" : "chevron.right"
    }
}
