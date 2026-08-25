# TestFlight (Phase 22)

```bash
./scripts/build-ios.sh check        # compiles for iOS — needs no Apple account
./scripts/build-ios.sh simulator    # runs on a booted simulator
./scripts/build-ios.sh archive      # signed archive — needs the $99 account
```

`check` is the one that matters day to day. It answers the only question CI needs
to ask — does this compile for iOS — and requires no account, no team, and no
certificate.

## What blocks an actual TestFlight build

**An Apple Developer Program membership, $99/year.** Nothing else substitutes: a
free Apple ID can run the app on a connected device for seven days, but cannot
sign a build TestFlight will accept.

Everything up to the archive step is done and committed. The archive itself is
one command once the account exists.

## Prepared here

### The privacy manifest

`ios/Anees/PrivacyInfo.xcprivacy`. Required by App Store review since 2024, and
its absence is a rejection that arrives *after* the upload finishes rather than
before it starts.

Anees declares little, and that is a consequence of earlier decisions rather
than an omission: voice recordings and handwriting photographs are deleted after
upload, there is no advertising identifier, no tracking, and no third-party
analytics. What is collected — the parent's email, the child's name and age, and
their progress — is declared, linked to the user, and marked as not used for
tracking.

Audio and photographs are declared **even though neither is retained**. Apple's
question is whether data is collected, not whether it is kept, and answering it
honestly costs nothing.

Two required-reason APIs are declared: `UserDefaults` under CA92.1 (this app's
own data only — whether onboarding has been seen), and file timestamps under
C617.1 (the temporary WAV the recorder writes and then deletes). An undeclared
use of either is a rejection.

### The app icon

There was none, and an app cannot be submitted without one.

`scripts/make-app-icon.py` produces the 1024×1024 asset. Run with a path it
composites the real logo onto an opaque cream square; run bare it draws a
stylised owl from the design system's own palette.

**The placeholder is not the shipping icon.** It exists so the project has a
valid, submittable asset while the real artwork is prepared, and it is
deliberately a clean abstraction rather than an approximation of the mascot — a
crude copy of the logo looks like the logo done badly.

Replace it before submitting:

```bash
backend/.venv/bin/python scripts/make-app-icon.py path/to/anees-logo-1024.png
```

The script asserts the result has **no alpha channel**. A transparent icon is
rejected at upload, which is a slow way to discover it.

### Version and build numbering

`MARKETING_VERSION` 1.0.0 and `CURRENT_PROJECT_VERSION` 1, both in `project.yml`
so they live with the source rather than in Xcode's UI.

**`CURRENT_PROJECT_VERSION` must increase for every upload.** App Store Connect
rejects a build number it has already seen, and that rejection also arrives after
the upload completes.

`manageAppVersionAndBuildNumber` is false in the export options so Xcode does not
silently rewrite them — the committed source and the uploaded build should agree.

### Debug symbols

`DEBUG_INFORMATION_FORMAT` is `dwarf-with-dsym` and `uploadSymbols` is true.

Without them a TestFlight crash report is a list of memory addresses, which is
exactly as useful as no crash report at the moment someone needs one.

### Signing

Left automatic, with no team id committed. Filling one in would put a specific
developer's account into a shared repository; Xcode reads it from the signed-in
Apple ID, and CI passes it explicitly.

## Before the first upload

1. Enrol in the Apple Developer Program.
2. Register the bundle id `com.anees.app` in the developer portal.
3. Create the app record in App Store Connect.
4. Replace the placeholder icon with the real logo.
5. Point `API_HOST` at the deployed backend — **a device build must have this**,
   because `localhost` on an iPhone is the iPhone.
6. `./scripts/build-ios.sh archive`
7. Upload, then add internal testers. Internal testing needs no review; external
   testing does.

## What testers should be asked to check

The parts nothing automated can reach:

**The two hardware flows.** Recording a letter and photographing handwriting are
untestable headless, and both have a format requirement that fails at the server
if it is wrong — WAV rather than m4a, JPEG rather than HEIC. They are handled in
code and have never run on a device.

**Permission prompts.** Whether the Arabic microphone and camera strings read
naturally, and whether denial is handled gracefully rather than leaving a dead
screen.

**Arabic speech.** `ar-SA` is a downloadable voice on some devices. The app
detects its absence and says so, but that path has never been seen.

**Real children's voices and handwriting.** Both models' accuracy on the actual
audience is unmeasured — the notebook's pronunciation test was 21/28 on adult
recordings, and handwriting is 92.8% on clean dataset glyphs rather than
photographs. Beta testing is the first opportunity to find out, and it is worth
treating as a measurement rather than a smoke test.

**Small screens.** The letter grids were unusable on an iPhone SE before Phase 18
and are now adaptive, but that fix has been verified by reading the layout rather
than by looking at one.

## Honest status

**The app has still never been run.** As of writing, Xcode 26.6 is installed and
its licence accepted, but the iOS platform component was still downloading — so
even the unsigned compile has not completed.

Fifty-nine files typecheck against the macOS SDK, every view model is exercised
over intercepted HTTP, and the UI audit passes. None of that is the same as
having seen it launch.
