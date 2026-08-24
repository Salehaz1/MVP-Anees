# Arabic RTL (Phase 3)

Arabic is not a translation layer over an English app — it is the language Anees is
written in. Layout direction is therefore a property of the **product**, not of the
device: a child whose iPad is set to English still gets the Arabic app, laid out
correctly.

## How it is applied

One modifier at the root scene, in [`AneesApp.swift`](../ios/Anees/AneesApp.swift):

```swift
ContentView().aneesRightToLeft()
```

`aneesRightToLeft()` ([Core/RightToLeft.swift](../ios/Anees/Core/RightToLeft.swift)) sets
three environment values together — `layoutDirection`, `locale`, and `calendar`. Setting
the direction alone would leave dates and numbers formatted for the device's locale
instead of the app's.

This is what makes RTL **structural** rather than cosmetic. Everything downstream
resolves from `layoutDirection`:

| Resolves automatically | Because |
|---|---|
| `HStack` child order | first child sits at the leading (right) edge |
| `.leading` / `.trailing` alignment and padding | semantic, not absolute |
| `ScrollView` resting position | starts at the leading edge |
| Navigation push/pop direction | pushes leftward, back-swipe from the right |
| `.transition(.move(edge: .leading))` | SwiftUI offers no `.left`/`.right` edge |
| `Image(systemName: "chevron.backward")` | semantic SF Symbol |

Right-aligning text would have delivered none of these.

## Rules

**Never use `.left` or `.right`.** Use `.leading` / `.trailing`. `scripts/typecheck-ios.sh`
will not catch a violation — a grep will:

```bash
grep -rnE "\.(left|right)\b" ios/Anees --include="*.swift"
```

**Never manually flip a chevron.** Use `AppIcons.back` / `AppIcons.next`, which are the
semantic symbols `chevron.backward` / `chevron.forward`. They resolve direction from the
environment.

This one bit an earlier draft of this codebase. `chevron.left` and `chevron.right`
**already auto-mirror** under RTL, so branching on `layoutDirection` to pick between them
double-flips and lands on the wrong direction — and only in Arabic, which is the only
configuration that ships. `RightToLeftTests.testNoDirectionalIconNamesLeftOrRight` guards
against the regression.

**Isolate mixed-direction runs.** Digits, slashes, `%`, emails, and Latin text are
bidi-neutral and absorb the surrounding direction. `"السؤال 3 / 10"` renders as
`"السؤال 10 / 3"` without isolation.

```swift
Text("\("3 / 10".bidiIsolated)")   // score, ratio, any neutral run
Text(email.forcedLTR)              // email, URL, phone number
```

The Hangman prototype in `Game Center/` hit exactly this and solved it the same way.

**Give multi-line Arabic its leading.** `Font` alone does not leave room for stacked
harakat. Use `.arabicText()` for body copy and `.arabicReadingText()` for story text.

## Numbers, percentages, dates

All in [`Core/AppLocale.swift`](../ios/Anees/Core/AppLocale.swift). Two decisions there are
deliberate and both contradict what the locale would do on its own:

**Digits are Western (`48`), not Eastern Arabic-Indic (`٤٨`).** The locale identifier pins
`ar_SA@numbers=latn`. Every approved mockup shows Western digits; without the keyword,
`ar_SA` renders Eastern digits on many configurations and a score changes shape depending
on where the device thinks it is.

**The percent sign is `%`, not `٪`.** Left alone, `ar_SA` emits U+066A ARABIC PERCENT SIGN.
That is typographically correct Arabic, but the mockups show `87%` and `60%`, and `٪` beside
Latin digits reads inconsistently. Pinned via `percentSymbol`.

Both are single-line changes if the product decides otherwise later.

**The week starts on Saturday.** ICU reports Sunday as first weekday for `ar_SA`, which
would shift every bar in the parent dashboard's weekly chart one column left of its label.
Set explicitly on `AppLocale.calendar`.

## Verifying

```bash
./scripts/verify-locale.sh    # runs the locale assertions as an executable
./scripts/typecheck-ios.sh    # typechecks all SwiftUI sources
```

`verify-locale.sh` exists because neither XCTest nor Swift Testing ships with Xcode
Command Line Tools — the real suite in `ios/AneesTests/` cannot run until Xcode is
installed. Locale rendering fails silently rather than crashing, so it gets an executable
check that runs anywhere Swift does. It mirrors `AppLocaleTests` and must be kept in sync.

In Xcode, `LayoutDirectionPreview` (DEBUG only) renders any view in both directions side by
side. A layout that is structurally hardcoded looks identical in both; a correctly mirrored
one does not.

```swift
#Preview {
    LayoutDirectionPreview { HomeView() }
}
```
