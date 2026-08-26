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
    /// Choosing an existing photo rather than taking one.
    static let photoLibrary = "photo.on.rectangle"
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
    // These are the *semantic* SF Symbols: `backward`/`forward` resolve to the
    // correct visual direction from the environment's layout direction, so they
    // point left in LTR and right in RTL with no branching at the call site.
    //
    // Do not substitute `chevron.left`/`chevron.right` here. Those already
    // auto-mirror under RTL, so flipping them manually double-flips and lands
    // back on the wrong direction — a bug that only appears in Arabic and
    // therefore only in the shipping configuration.

    /// Moving *back* in a flow. Points right in Arabic.
    static let back = "chevron.backward"
    /// Moving *forward* in a flow. Points left in Arabic.
    static let next = "chevron.forward"
    /// Larger arrow variants for standalone navigation controls.
    static let backArrow = "arrow.backward"
    static let nextArrow = "arrow.forward"
}
