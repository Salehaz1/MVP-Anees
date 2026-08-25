# Anees — session handoff

Paste everything below into a new Claude Code session, started in
`/Users/alenazi/Desktop/anees/Anees`.

---

## CONTEXT FOR THE NEW SESSION

You are continuing work on **Anees (أنيس)** — a native iOS Arabic literacy app
for children aged 6–11, with a FastAPI backend and Supabase. The project is
being built in numbered phases from a master spec. **Phases 0–22 are complete.**

Read `docs/` before changing anything. Twenty-one documents record not just what
was built but *why*, including measurements and rejected alternatives. Several
decisions look arbitrary without them and are not.

### The rule that governs this project

**Build one phase at a time. Implement, test, document, commit, report, then
STOP and wait for approval.** Do not start the next phase unprovoked. Every
phase ends with a report in this shape:

```
PHASE / STATUS / COMPLETED / FILES CREATED / FILES MODIFIED /
EXISTING CODE REUSED / TESTS / ISSUES / GIT COMMIT / NEXT PHASE
```

### The habit that has mattered most

**Run things. Do not reason about whether they work.** Nearly every significant
bug in this project was found by executing something, never by reading it:

- The Arabic locale emits `٪` not `%` — found by compiling and running a
  formatter, after the test asserting `%` had already been written.
- `light_normalize` stripped tanwīn, silently discarding every تنوين
  correction — one of the five categories the app teaches.
- Arabic clitics (و ف ب ل ك ال) made every correction to a prefixed word look
  like a hallucination.
- The container could not import without numpy, the datasets were missing from
  the image, and BM25 imported pandas — three deployment bugs, none visible in
  the source.
- A `pipefail` + `grep -q` race made a container check fail only under load.

If a claim can be measured, measure it before writing it down.

---

## WHERE THE PROJECT IS

**Branch:** `feature/deployment` (clean). `develop` holds everything through
Phase 20; phases 21–22 are on `feature/deployment` awaiting merge.

**Last commits:**
```
b00f53c feat: prepare for TestFlight
6eb08d5 chore: remove the stale backend/.dockerignore
2a434e2 feat: containerise the API and add deployment configuration
```

### Verification — run this first, every time

```bash
export DEVELOPER_DIR=/Library/Developer/CommandLineTools   # see TOOLCHAIN below
./scripts/verify-all.sh
```

Eight suites, all currently green:

| Suite | Covers |
|---|---|
| `typecheck-ios.sh` | 59 Swift files compile |
| `audit-ui.py` | design tokens, RTL, accessibility, touch targets, motion |
| `verify-logic.sh` | 190 Swift checks, executed against the real sources |
| `pytest` | **297 backend tests** |
| `verify-api-contract.py` | client and server agree on all 19 paths |
| `verify-sql.sh` | RLS and constraints on a real throwaway Postgres |
| `audit-security.py` | no secrets in files *or history*; 16 protections have tests |
| `verify-container.sh` | the Docker image builds and actually serves |

---

## WHAT EXISTS

### Backend — `backend/`, FastAPI, 22 endpoints, all implemented

Every one of the six learning modules is working and has been verified against
the **live Groq model**, not only mocks:

| Module | Endpoint | Built on |
|---|---|---|
| ✍️ مصحح الكتابة | `POST /writing/check` | `src/spell_checker.py` prompt, verbatim |
| 📖 رفيق القراءة | `/reading/{generate,questions,complete}` | `src/rag.py` prompts + retrieval |
| 🗣️ محسن النطق | `/pronunciation/{letters,reference,evaluate}` | wav2vec2, extracted from the notebook |
| ✏️ مقيم الخط | `/handwriting/{letters,evaluate}` | `Handwriting Enhancer/evaluator.py`, imported |
| 📚 اصنع قصتك | `/stories/{topics,characters,create,library,favorite}` | shares composition with reading |
| 🎮 لعبة الكلمات | `/game/{start,answer,complete}` | `src/aneeswordgame.py` |

Plus `/health`, `/ready`, `/auth/me`, `/progress/child/{id}`,
`/progress/achievements`.

**Architecture rules that must not be broken:**

- The iOS app **never** contacts a model provider. Every AI call goes through
  FastAPI, which holds the keys.
- Every model call goes through `ai_service`. That is the only place with the
  timeout, retry, rate limit, and safety screening — a feature service calling
  a provider directly bypasses all six.
- **RLS is the security boundary, not the API layer.** The backend holds a
  service-role key that bypasses every policy, so ownership is enforced in the
  database. Verified against a real Postgres, not asserted.

### Database — Supabase, migrations applied to the live project

14 tables, 3 views, RLS on everything, verified: a parent reaches their own
children and nothing else. `scripts/verify-sql.sh` proves it locally before
anything touches production.

### iOS — `ios/`, 59 Swift files, SwiftUI, Arabic-first RTL

Complete: splash, onboarding, auth, child profiles, home, library,
achievements, parent dashboard, and **all six activity screens**. No
placeholders remain.

**The app builds and runs.** Verified on an iPhone 17 Pro simulator immediately
before this handoff — onboarding and login render correctly in RTL with the
right palette.

---

## THREE FORMAT CONTRACTS THAT FAIL SILENTLY IF BROKEN

These were each found the hard way. Do not change them without reading why.

1. **Pronunciation audio must be 16 kHz mono Linear PCM WAV.** The backend
   decodes with `soundfile`, which has no AAC support, and `AVAudioRecorder`
   defaults to m4a. Anything else produces an upload the server cannot read.
2. **Handwriting images must be JPEG or PNG.** iOS captures HEIC and OpenCV
   cannot decode it. The app converts before upload.
3. **`ar_SA` renders Eastern Arabic-Indic digits and `٪`.** `AppLocale` pins
   `@numbers=latn` and `percentSymbol = "%"` to match the approved mockups.

---

## WHAT IS HAPPENING RIGHT NOW

`feature/deployment` is **merged into `develop`** (`fa93648`). Nothing is pushed
to `origin`; `main` is still back at Phase 0, awaiting a release merge.

The demo-credentials bug described in earlier versions of this file **was fixed**
in `90ca83f` — that commit landed after this document was first written, so the
document was stale on arrival. `DemoCredentialsHint` now renders only when
`AppConfig.usesMockBackend` is true, and carries a warning that mock auth and the
real backend do not compose.

To run the walkthrough against the mock backend:

```bash
SIMCTL_CHILD_ANEES_USE_MOCK=1 xcrun simctl launch \
  84049BAB-F4BF-40F1-9166-744BFD41E264 com.anees.app
```

### The mock backend cannot show you the whole app

`MockAuthService` mocks *auth only*. There is no mock `AneesAPI`. Any screen that
calls the API — مكتبتي, إنجازاتي, لوحة الأهل, and all six activities — gets a 401
on the mock token and the app signs out to the login screen. Observed, not
theorised: tapping مكتبتي in mock mode returns you to login.

**So the remaining unseen screens can only be reached by signing in with a real
Supabase account.** Screens confirmed rendering so far: splash, onboarding,
login, child selection, create-child-profile, and home.

### `simctl uninstall` does not clear the Keychain

The session survives a reinstall, so the app resumes signed in and skips
onboarding entirely — `AppSession.restore()` short-circuits on a stored session
before it ever consults `hasSeenOnboarding`. To actually reach onboarding you
must clear the stored session, not just reinstall.

---

## WHAT COMES NEXT

### Immediately

1. **Fix the demo-credentials hint** (above).
2. **Finish the simulator walkthrough.** Every screen has now been built but
   only two have been *seen*. Check: home grid, all six activity screens, the
   parent dashboard chart, the achievements grid, and the library.
3. Merge `feature/deployment` into `develop`.

### Phase 23 — App Store (the last spec phase)

Icon, screenshots, description, privacy information, age rating, metadata,
production build. Much is prepared in `docs/testflight.md`.

**Blocked on an Apple Developer Program membership, $99/year.** The user said
in Phase 4 they do not have one. Nothing substitutes — a free Apple ID runs the
app on a device for seven days but cannot sign a build TestFlight accepts.

---

## THE THREE OPEN QUESTIONS — ANSWERED 2026-08-25

All three were put to the user and all three resolved to **no code change**.
Do not re-ask them.

1. **Home screen: 4 tiles or 6?** → **Six.** The spec's Phase 14 wins over the
   older mockup. This is what was already built; `LearningModule.available` stays
   as it is. Verified rendering on the simulator: six tiles plus صديقي الصوتي
   greyed out with a `قريبًا` badge.
2. **Pronunciation reference audio** → **keep on-device `ar-SA` speech.** The
   Noorani Qaida clips are not being licensed, so
   `scripts/build-pronunciation-references.py` should stay unused and its
   `--i-have-cleared-the-licensing` guard stays in place.
3. **App icon** → **the placeholder stays for now.** Revisit only when an actual
   submission is being prepared:
   `backend/.venv/bin/python scripts/make-app-icon.py path/to/logo-1024.png`

---

## KNOWN LIMITATIONS — STATED HONESTLY, DO NOT OVERSELL

- **Pronunciation accuracy on children's voices is unmeasured.** The notebook's
  own test was 21/28 on *adult* recordings. Children's voices are higher-pitched
  and less consistent than the model's training data, so the real rejection rate
  is likely worse. Measuring it needs recordings of children — a consent
  question, not an engineering one.
- **Handwriting is 92.8% top-1 / 98.8% top-3** on 9,501 held-out *dataset
  glyphs*. Accuracy on phone *photographs* — shadows, ruled lines, pencil — is
  still unmeasured.
- **Generated Arabic is not grammar-checked.** Phase 11 produced
  "سمع صوته صديقه يطلبها", which is not clean. Safety, shape, and grounding are
  verified; grammar is not. Running generated text back through the Phase 8
  corrector is the obvious fix.
- **Rate limiting is in-process.** Two instances means twice the intended limit.
  `fly.toml` and `render.yaml` both pin one instance. **This must move to Redis
  before scaling out** — the single most important pre-scale change.
- **Groq's free tier throttles hard.** Two consecutive writing checks without
  ~35 seconds between them return 429. A classroom would exceed it.
- **Nothing is deployed.** The image builds and serves locally against real
  Supabase; no cloud account exists.
- **The word-game question cache is never pre-warmed.** First rounds after a
  fresh deploy will be short while it fills.

---

## TOOLCHAIN HAZARD — READ THIS OR LOSE AN HOUR

Xcode 26.6 is installed. On macOS, `git`, `swiftc`, and `xcrun` all shim
through `xcode-select`, so **installing Xcode broke every verification script
without a line of them changing.**

The scripts now resolve the Command Line Tools SDK and compiler themselves, but
**`git` still needs this exported**:

```bash
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
```

**The hazard cuts both ways, and the earlier version of this file only
documented one direction.** That same export *breaks* every simulator and build
tool, because `simctl` and `xcodebuild` ship only with full Xcode:

```
xcrun: error: unable to find utility "simctl", not a developer tool or in PATH
```

So use the right one per task, rather than exporting one globally:

| Task | `DEVELOPER_DIR` |
|---|---|
| `git`, `./scripts/verify-all.sh` | `/Library/Developer/CommandLineTools` |
| `simctl`, `xcodebuild`, `./scripts/build-ios.sh` | `/Applications/Xcode.app/Contents/Developer` |

Also: the simulator control tooling reports `Input send … timed out; the
simulator likely rebooted` for a gesture that simply timed out. The device is
usually still booted — check with `simctl list devices booted` and retry the
gesture before re-booting anything.

Other environment notes:

- **Backend venv is Python 3.14** at `backend/.venv`. TensorFlow has no 3.14
  wheels — the handwriting model loads via **Keras 3 on the PyTorch backend**
  instead, same weights, no TensorFlow.
- **Docker runs through colima.** `colima start` if the daemon is down.
- **Postgres 16** is installed via brew for `verify-sql.sh`.
- Secrets live in `backend/.env` and `ios/Config/Secrets.xcconfig`, both
  gitignored and both verified absent from git history.

---

## HOW TO WORK ON THIS

- **Reuse, do not rewrite.** The spec is explicit and the audit
  (`docs/project-audit.md`) records what already existed. Prompts are copied
  verbatim with drift tests (`scripts/sync-writing-prompt.py`); `evaluator.py`
  is *imported*, not reimplemented.
- **Comment the why, never the what.** Every non-obvious decision in this
  codebase says why it was made and what was rejected. Match that.
- **Arabic is the product, not a translation.** Every user-facing string is
  Arabic; `audit-ui.py` fails the build on an English one.
- **A child's mistake is never a failure state.** Wrong answers are amber, never
  red — `AppColors.error` is reserved for network and permission failures. There
  are tests asserting no feedback string contains "خطأ" or "فشل".
- **Never store child voice recordings or handwriting photographs.** Deleted
  after upload, on the device and on the server. Tests assert it; the privacy
  manifest declares it.
- **The server decides correctness.** Answer keys never reach the client, and
  scores come from what the server recorded — never a client-reported total.

---

## FIRST THING TO DO IN THE NEW SESSION

```bash
cd /Users/alenazi/Desktop/anees/Anees
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
./scripts/verify-all.sh
```

Confirm all eight suites are green, then report status and ask which of the
three open questions to act on before continuing.
