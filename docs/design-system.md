# Anees Design System (Phase 2)

Location: [`ios/Anees/DesignSystem/`](../ios/Anees/DesignSystem/)

Every visual value in the app comes from here. A raw `Color(...)`, `.font(.system(size: 17))`,
or `.padding(13)` in a feature view is a bug — add the token here instead.

## Files

| File | Contents |
|---|---|
| `AppColors.swift` | Brand, surface, text, semantic, and per-module accent colours |
| `AppTypography.swift` | Type scale + Arabic line-spacing constants |
| `AppSpacing.swift` | 4pt spacing grid + touch-target minimums |
| `AppCornerRadius.swift` | Rounding scale |
| `AppShadows.swift` | Elevation scale + `.appShadow(_:)` modifier |
| `AppIcons.swift` | Centralised SF Symbol names, including direction-aware chevrons |
| `AppButtons.swift` | `PrimaryButtonStyle`, `SecondaryButtonStyle`, `TertiaryButtonStyle`, `IconButtonStyle` |
| `AppCards.swift` | `.appCard()`, `LearningModule`, `ActivityCard`, `StreakCard`, `TipCard`, `StatCard`, `AppProgressBar` |
| `AppControls.swift` | `SectionHeader`, `AppTextField`, `AppChip`, `AppBadge`, `AnswerOption`, `AppTab`, `AppTabBar` |
| `DesignSystemGallery.swift` | Preview-only spec sheet showing every token on one canvas |

## Decisions and why

**Light appearance only.** The cream ground and coral mascot *are* the brand; a dark
inversion reads as a different product. The audience is 6–11 and uses the app in
supervised, well-lit settings. Dark mode is deliberately out of scope — revisit in
Phase 18 only if testing asks for it.

**The palette is sampled from the logo, not invented.** Coral `#EE6C4D` is the owl's
outline and the wordmark; teal `#2A8C7C` is its wing and the tagline; mint `#D5E9DF` is
the blob behind the mascot; amber `#F5A623` is the star. The cream `#FDF8F3` ground is the
logo's own background. An earlier draft of this file guessed these values from a written
description and was materially off — brighter and more saturated than the real brand.

**Colours in Swift, not an asset catalog.** Asset catalogs are directories of XML
that are painful to review and edit outside Xcode, and this project is developed in
VS Code. Swift literals keep the palette diffable, greppable, and editable anywhere.
The trade-off is no automatic light/dark variants — acceptable given the decision above.

**Type scale runs one step larger than a Latin-first app.** Two reasons compound:
Arabic diacritics sit above the line and several letters descend below it, so Arabic
set at Latin sizing loses harakat legibility; and the reader is still decoding letter
shapes rather than recognising whole words. Body copy starts at 18pt. `Font.system(size:)`
scales with Dynamic Type automatically in SwiftUI, so this stays accessible.

**Arabic needs explicit line spacing.** `Font` alone does not give enough vertical air
for stacked harakat. `AppTypography.lineSpacing` (6pt) and `readingLineSpacing` (12pt)
must be applied via `.lineSpacing(_:)` on any multi-line Arabic text.

**Touch targets start at 56pt, not Apple's 44pt.** Children have less precise motor
control and often tap one-handed while holding the device.

**Shadows are warm, not black.** On a cream ground a neutral-black shadow reads as grey
haze and dirties the palette. All elevation uses a tinted `AppColors.ink` at low opacity.

**Presses scale, they don't dim.** Young children read squash-and-stretch as "it worked"
more reliably than an opacity change. Every button style scales on press with a spring.

**Wrong answers use `warning`, never `error`.** `AppColors.error` is reserved for genuine
failures — network, permissions. A child who misspells a word sees encouraging amber, not
alarming red. This is a product rule enforced by the palette.

**Each module owns a pastel fill plus a saturated icon tint.** Activity tiles are flat
coloured rectangles on cream, not white cards with a small colour chip — the pale fill does
the work a shadow would. A child who cannot yet read the label still recognises an activity
by its colour and glyph. `LearningModule` binds each module's title, subtitle, icon, fill,
and accent together as one type, so they cannot drift apart between the home grid, the
parent dashboard, and the progress screens.

**Direction-aware icons live in `AppIcons`.** `AppIcons.back(_:)` and `.next(_:)` take a
`LayoutDirection` and return the correct chevron, so RTL is handled at the source rather
than at each call site. Full RTL is Phase 3; the design system is already built for it —
all layouts use leading/trailing, never left/right.

## Verifying without Xcode

```bash
./scripts/typecheck-ios.sh
```

Typechecks all SwiftUI sources against the macOS SDK using Command Line Tools. Catches
syntax and type errors across the whole app. Does **not** cover iOS-only APIs or `#Preview`
bodies — the preview macro is implemented by a plugin that ships inside Xcode.app, so the
script strips `#Preview` blocks before checking. Visual verification requires Xcode.

## Open discrepancy: home screen module count

The approved mockup's home screen shows **four** activity tiles (مصحح الكتابة، رفيق القراءة،
لعبة الكلمات، اصنع قصتك) plus the locked صديقي الصوتي. The build spec's Phase 14 lists **six**
(adding محسن النطق and مقيم الخط).

`LearningModule.available` currently returns all six, following the spec. The two modules absent
from the mockup were assigned pastels from the same family — pronunciation gets a pale sky
`#DCEBF2`, handwriting a pale peach `#FCE7DA`. If the mockup is the newer decision and those two
modules belong somewhere other than the home grid, changing `LearningModule.available` is a
one-line fix.
