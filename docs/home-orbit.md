# The home orbit

The home screen is the owl in the middle of the six activities. The child picks
the owl up and carries it sideways; the ring of activities turns with the finger.
Letting go drops the nearest activity onto the top of the ring and marks it as
chosen. Tapping it — or the owl — sends the owl flying into it and the activity
opens. Tapping any other activity does all of that in one go.

```bash
./scripts/verify-logic.sh     # the المدار sections: 17 of them
./scripts/typecheck-ios.sh
python3 scripts/audit-ui.py --strict
```

## Files

| File | Contents |
|---|---|
| `Features/Home/Orbit/OrbitModel.swift` | `OrbitGeometry`, `OrbitMetrics`, `OrbitInteraction` — no SwiftUI |
| `Features/Home/Orbit/OrbitView.swift` | the ring, the gestures, the owl's place in it |
| `Features/Home/Orbit/OrbitBubble.swift` | one activity on the ring |
| `Features/Home/HomeHeader.swift` | the teal wave, the wordmark, the child chip |
| `Features/Home/LearningProgressCard.swift` | progress, streak, lessons remaining |
| `DesignSystem/AneesOwl.swift` | the mascot, drawn in paths |

`HomeView` gives the orbit a size, tells it when an activity is open, and
presents whatever it asks for through the same sheet and the same
`ActivityDestination` the old grid of tiles used. Nothing about how an activity
opens changed.

## Decisions and why

**The rules are a value type, not view state.** `OrbitInteraction` is a struct
with mutating verbs — `grab`, `drag`, `release`, `focus`, `launch`, `reset`. The
view calls them, wraps the ones that should animate in `withAnimation`, and
draws the result. Every rule — a tap is not a drag, a release always lands on a
bubble, going home takes the short way — is stated once and runs headless in
`scripts/logic-probe`. A gesture handler full of `@State` cannot be tested
without a simulator, and the simulator is the slowest thing in this project.

**Angles are in screen space, and the ring opts out of right-to-left.** This was
found by running it, not by reading it. SwiftUI mirrors x under a right-to-left
layout for `offset` and for every `Shape` — so the first build ran the
activities round the ring backwards, sent the owl the opposite way to the finger
carrying it, and put its wing on the wrong side. A circle has no leading edge.
The ring sets `layoutDirection` to left-to-right for its geometry and hands the
reading direction back to the label inside each bubble; `AneesOwl` does the same
for itself, because the owl in the logo faces one way.

**Bubbles animate their angle, not their position.** `OrbitBubble` is
`Animatable` over the angle. Animating the x/y offset computed from it would
move a bubble in a straight line, and a 120° turn would cut through the owl.
The scale depends on the angle too, so everything that feeds it — `emphasis`,
`launch` — is in the animatable data; anything left out is read at its final
value on the first frame and pops.

**The top bubble grows with the finger, not with a timer.** `emphasis` rises
over the first 28 points of drag. Tying it to distance means there is no
animation in flight to fight with the un-animated updates a drag sends sixty
times a second.

**A flick carries the ring one bubble, never more.** `settled(from:projected:)`
clamps momentum to one step. A six-year-old's release is rarely clean, and a
ring that spins three places on a twitch selects something they never aimed at.

**Going home is the nearest zero, not zero.** `rotation` accumulates, so after
three turns it is 1080. Animating that to a literal 0 would unwind all three.

**The owl is on an elastic.** It follows the finger one-to-one and then
resists, never passing half the ring's radius. Its nest and its shadow stay in
the middle. That is what keeps it reading as the centre of the ring while it is
somewhere else.

**The owl is drawn, not imported.** The project had no mascot artwork — every
screen used 🦉. `AneesOwl` is the logo's owl in paths: the wing has to move on
its own, and the same drawing is 38 points in the header and 130 in the orbit.

**The bubble icons are drawn, not cut from the mockup.** `ModuleIllustration`
redraws the mockup's six illustrated icons in paths. The mockup is one flattened
picture in which each icon is about 55 × 40 pixels with the bubble colour baked
in behind it — too small to be sharp on a phone. Each icon is painted in its own
module's accent rather than the mockup's shared purple, so activities stay
distinguishable by colour; the sparkles stay amber and the check stays green.
The activity screens' own headers still use the SF Symbols from `AppIcons`.

**A drag that starts on the owl disables the page's scrolling.** The home tab
scrolls, because مجموعة الألعاب and نصيحة اليوم sit below the orbit. Without
`scrollDisabled` the page moves whenever the child's finger drifts vertically.

**`onEnded` is not the only way a drag ends.** The system can take a touch away
— an incoming call, an edge gesture — without calling it. A `@GestureState`
flag catches that and lands the ring on a bubble, so the owl is never left
enlarged in mid-air.

**The ring is sized by height as well as width.** `HomeView.orbitSide(in:)`
budgets the viewport so the progress card is on the first screen, clamped to
280–420 points.

## What changed for the child

- **رفيق القراءة is offered again.** It was built and live but left off the
  five-tile grid. `LearningModule.available` is now six, in ring order.
- **Three activities are renamed** to match the approved design: تحسين النطق,
  تصحيح الكتابة, تقييم الخط. The names come from `LearningModule.title`, so the
  activity screens changed with the home screen.
- **Points are on the home screen** for the first time, in the child chip. The
  chip is the old avatar button: tapping it still switches child.
- **The greeting no longer changes with the time of day.** It is "مرحبًا يا بطل!" over "ماذا تتعلم اليوم مع أنيس؟" — formal Arabic, not the mockup's "وش".
- **The owl is still the code-drawn one.** Swap it for the original artwork when that file exists; the wing must be a separate piece for the wing animation.
- **Opening an activity from the ring now times it.** The sheet carries
  `.timed(as:api:childId:)`, which reports how long it was on screen when it
  closes. That is what the dashboard's weekly chart is built from — see
  [dashboard.md](dashboard.md).
- **مجموعة الألعاب is per child.** `GamesEntry(childId:)` stores stars under the
  child's id, so siblings on one phone no longer share them.

## Accessibility

Each bubble is a button and opens its activity directly; nothing requires a
drag. The owl is an adjustable element — swiping up or down turns the ring one
activity at a time — and its value is the activity on top.

With Reduce Motion on, the ring still turns under the finger, because that is
the control and not a decoration. What goes: the snap is instant, the owl does
not fly, the wing does not beat, and the activity opens at once.

## What still needs a device

Whether the drag *feels* right under a child's finger, and haptics — the
simulator plays neither.
