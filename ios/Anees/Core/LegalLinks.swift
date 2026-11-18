import Foundation

/// Every link that leaves the app, in one place.
///
/// Both are shown only behind the parent gate (the subscription screens), as
/// the App Store's Kids Category requires for any link out of the app. Apple
/// also requires both on the purchase screen and in the App Store listing.
///
/// PLACEHOLDERS — replace with the published pages before submitting.
enum LegalLinks {
    /// Terms of Use (EULA). Apple's standard EULA can stand in if Anees does not
    /// publish its own: https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
    static let termsOfUse = URL(string: "https://example.com/anees/terms")!

    static let privacyPolicy = URL(string: "https://example.com/anees/privacy")!
}
