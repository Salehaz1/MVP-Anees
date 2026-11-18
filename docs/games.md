# 🎮 مجموعة الألعاب — the games section

Six offline mini-games behind one card on the home screen. Additive: the only
change to code that existed before is a single line in `HomeView`.

## Where it lives

```
ios/Anees/Features/Games/
├── GamesEntry.swift        the card, its state, and the cover — the whole integration
├── GamesHubView.swift      the hub: star band, six tiles, haptics toggle
├── GamesCatalog.swift      enum MiniGame — one case per game, all its metadata
├── GamesDestination.swift  MiniGame → its screen
├── Shared/                 theme, Arabic helpers, word bank, progress, GameKit
└── <Game>/                 one folder per game, model + view in one file
```

Adding a game is: a case in `MiniGame`, the metadata the compiler then demands, a
line in `GamesDestination`, and a folder. Nothing outside `Features/Games` knows
the type exists.

## The one line

`HomeView` gained `GamesEntry()` between the activity grid and the tip card. It
gained no `@State`, no sheet binding, and no knowledge of what a `MiniGame` is —
the card, the presentation state, the cover, and the progress object all live
inside `GamesEntry`. Removing the section again is deleting one line and one
folder.

Nothing else was touched: no existing screen, component, service, model, or
endpoint, and no migration. `scripts/audit-ui.py` and `scripts/verify-logic.sh`
both pass at their pre-existing baselines.

## Why it is offline

Every other activity needs the backend because only the backend can grade an
essay or a photograph. A word puzzle does not, and a games section that fails on
hotel wifi is one a child stops opening. `GamesWordBank` is a local table of ~85
words — drawn from the vocabulary already curated for the Hangman prototype in
`Game Center/`, extended to cover the letter counts the puzzles need.

The same consequence: no new table, no new endpoint, no new API model, and no
way for a game a child can replay twenty times to move the points the backend
awards for graded work. Games progress is `UserDefaults` under `anees.games.`,
and it only ever improves — a bad round never takes back a star.

## The two prototypes this rebuilds

**`Game Center/wordle.py` → كلمتي.** Three changes carry most of it. Three
letters at easy, because a five-letter Arabic word is a hard puzzle for an adult.
A category on screen from the start, so the round has a foothold. And duplicate
letters scored with the standard two-pass count — the prototype used `find`,
which marks the first occurrence and misreads every word with a repeated letter:
رمّان, فلفل, سكّر.

**`Game Center/HangmanGame/` → أنقذ البالون.** The mechanic is real spelling
practice and is kept. The gallows is not: drawing a child a hanging body, limb by
limb, for spelling badly is not something this app should do. A balloon losing
air says the same thing about running out of chances and nothing at all about the
child. The 40-word category table is carried over and extended; the six PNG
stages are replaced by a drawn balloon that deflates continuously rather than in
six steps.

## Arabic: the two things that bite

**Characters are grapheme clusters.** `Array("قَمَر")` is `["قَ", "مَ", "ر"]` —
the marks are *inside* the letters. Anything that walks a vowelled word has to
walk `unicodeScalars`. Written the obvious way, `stripDiacritics` silently
returned its input unchanged and مغامرة الحركات generated an empty round that it
dutifully reported as a finished round of zero. `GamesArabic` exposes both:
scalar sets for parsing, `Character` forms for the call sites that hold one mark
on its own.

**Splitting a word breaks its shaping.** مغامرة الحركات tints one letter of the
word it is asking about. Rendered as three `Text`s it would come out as
disconnected glyphs, so it is one `AttributedString` with a range coloured, and
the offset is a *character* offset — how many letters precede the target, not the
target's scalar index.

Folding (`GamesArabic.fold`) maps أ إ آ → ا, ة → ه, ى → ي, so a child who knows
the word is not failed on where the hamza sits. كلمتي's answers are additionally
restricted to words spellable from the 28 keyboard keys — otherwise the answer
would contain a letter with no key to press.

## RTL

Structural, not decorative. The first letter of a word lands in the rightmost
slot in رتّب الحروف because the app is laid out `.rightToLeft` and `HStack` puts
index 0 on the right — there is no mirrored code path. The timer bar drains from
the leading edge. `.aneesRightToLeft()` is re-applied on both presentation
boundaries rather than assumed, and `GamesSectionUITests` asserts the close button
is on the right half of the screen in both the hub and a game.

## Testing

- `scripts/verify-logic.sh` — ~490 checks over the games: Arabic folding, the
  word bank's shape, كلمتي's duplicate-letter marking, رتّب الحروف never handing
  over a pre-solved tray, صيد الحروف's distractors, مغامرة الحركات generating a
  question from every vowelled word, and the progress store's only-improve rule.
- `ios/AneesUITests/GamesSectionUITests.swift` — signs in against
  `MockAuthService`, opens the card, plays into each of the six games, closes back
  out, and checks the home screen still has its five original tiles.

## Design notes

- **Three stars, not a percentage.** A percentage is a mark; a star is a reward.
  The graded activities are elsewhere in the app and stay that way.
- **Losing is never announced as losing.** `AppColors.error` says a child getting
  something wrong is not a failure state; the copy agrees with it.
- **Colour is never the only channel.** Every correct/wrong moment is also
  haptics and words, and every tile carries an `accessibilityValue` saying which
  verdict it is showing.
- `allowsHitTesting`, not `disabled`, wherever the fill *is* the feedback —
  `disabled` dims the label, which washes out the one thing the child is meant to
  read.
