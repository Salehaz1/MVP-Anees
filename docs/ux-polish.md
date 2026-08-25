# UX polish (Phase 18)

Fifty-nine SwiftUI files reviewed. The parts of that review a script can do
exactly are now a script, because a review by eye degrades the moment someone
adds a file.

```bash
python3 scripts/audit-ui.py     # the mechanical half
./scripts/verify-all.sh         # everything, including the audit
```

## What the audit checks

| Rule | Why |
|---|---|
| design tokens | a colour or size written inline will not change when the palette does |
| RTL | `.left`/`.right` and visually-absolute chevrons are wrong in Arabic, and Arabic is the only build |
| accessibility | an icon-only button with no label is invisible to VoiceOver |
| Arabic copy | an English string in `Text` is a visible defect in an Arabic-only product |
| touch targets | 44pt floor, measured on the *outermost* frame |
| reduced motion | a repeating animation with no check |

It found **17 issues on its first run**. All are fixed.

## What it found

### The design system had no icon scale

Sixteen call sites reached for `.font(.system(size:))` and picked their own
number — 20, 22, 28, 30, 52, 56, 88, 96. Phase 2 defined a scale for *text* and
nothing for glyphs, so every screen invented one.

The fix was to add what was missing rather than silence the rule:
`AppTypography.icon(_:)` and `.emoji(_:)`, with named sizes. Icons need a scale
for the same reason text does — without one the same visual weight ends up
spelled four ways across six screens.

One case survives deliberately: `AvatarView` computes its glyph size from the
requested diameter, because it is drawn at 48, 64, 80, and 120 points and a fixed
size would overflow the small circle or float in the large one. The rule was
narrowed to flag *literal* sizes only, since a value derived from a parameter is
not a magic number.

### A 36pt touch target

The age stepper's + and − buttons. Below Apple's 44pt minimum and well below the
56pt this project set for children, who have less precise aim than the guideline
assumes. The visible circle stays 36pt so the stepper does not dominate the row;
the tappable area is padded to 44.

The rule now measures the **outermost** frame, because a small shape padded out
is compliant and flagging the inner one would train people to ignore the rule.

## What the audit could not check, and I did by hand

### Dynamic Type would have clipped every button

`AppButtons` and `AppTextField` used `.frame(height:)`. At accessibility text
sizes an Arabic label needs more than 60 points, and a fixed height truncates
rather than grows — failing exactly the user who cannot afford to lose the label.

Now `minHeight` with vertical padding, so controls grow with the text.

### The letter grids were unusable on an iPhone SE

Pronunciation and handwriting used six fixed columns. On a 320pt-wide screen with
20pt margins that is roughly **40pt per cell** — under the touch minimum, on the
screen belonging to the child most likely to be handed an older phone.

All four grids are now `GridItem(.adaptive(minimum:))`, so they reflow to five
columns there and keep six on larger phones. Same change for the character and
achievement grids, where Arabic labels of very different lengths were crowding.

### Reduce Motion was ignored everywhere

Every animation now checks it — button presses, tile settles, screen
transitions, the onboarding pager, the splash.

None is removed, only made instant. They are all short and functional, and this
matters more than usual here: Reduce Motion is enabled for vestibular
sensitivity, and also by parents for children who find movement distracting —
the same child this app is trying to hold the attention of.

The one exception is documented in place: the pronunciation level meter still
animates, because its job is to show the microphone is hearing something and a
static bar would stop doing that job rather than doing it more calmly.

### Smaller things

- The password-reset sheet had a text field and no way to dismiss the keyboard.
- Story titles in the library were capped at one line; Arabic titles run longer
  than the Latin ones the row was eyeballed against, so they wrap to two.

## What still needs Xcode

Whether a layout *looks* right, whether an animation *feels* right, and whether
the camera and microphone flows work at all. None of that is checkable headless.

The audit covers the rules; it does not cover taste, and it does not cover
hardware.
