# The six activity screens

Every Home tile now opens a working screen. No placeholders remain — a grep for
the old ones returns nothing, and that is the bar this phase had to clear.

| Tile | Screen | Endpoint |
|---|---|---|
| ✍️ مصحح الكتابة | `WritingView` | `POST /writing/check` |
| 📖 رفيق القراءة | `ReadingView` | `/reading/generate`, `/questions`, `/complete` |
| 🗣️ محسن النطق | `PronunciationView` | `/pronunciation/{letters,reference,evaluate}` |
| ✏️ مقيم الخط | `HandwritingView` | `/handwriting/{letters,evaluate}` |
| 📚 اصنع قصتك | `StoryCreateView` | `/stories/{topics,characters}`, `POST /stories` |
| 🎮 لعبة الكلمات | `GameView` | `/game/{start,answer,complete}` |

No backend logic was added or duplicated. Every screen calls the existing
contract through the existing client.

## Shared, so six screens cannot disagree

`ActivityState` and `ActivityScaffold` carry loading, empty, error, and retry
once. Six copies would be six chances to forget a different state — and the
screen that forgets is the one a child gets stuck on.

Two rules the shared layer enforces:

**A retry appears only when retrying could work.** `ActivityFailure` takes
`canRetry` from `APIError.isRetryable`, so a 422 offers no button. Offering "try
again" on input the server will reject identically teaches a child the button
does nothing.

**429 shows the server's own message.** "محاولات كثيرة. انتظر قليلًا" is more
useful than a generic client string, and the backend knows which limit was hit.

## 401 is handled in one place

Not in six screens. `AneesAPI` calls `onUnauthorized` when the backend rejects a
token, and `AppSession` signs out from there — guarded so several in-flight
requests failing together produce one sign-out rather than a burst.

Six screens each remembering to handle a dead session is six chances to forget,
and the one that forgets leaves a child tapping a retry that can never succeed.

## Per-screen decisions

**Writing** keeps the text when a child taps "عدّل الجملة", so fixing one word
does not mean retyping the sentence. The character counter appears only near the
limit — present from the first character it reads as a warning rather than help.
The Phase 7 pipeline is untouched: safety, grounding, and similarity all run
server-side, and the screen renders what survives them.

**Reading** allows going back to earlier questions and rereading the passage
mid-quiz without losing answers. Comprehension rewards rereading; locking a child
out of a question teaches them to rush. Options show as *selected*, never correct
or wrong — the key is not on the device, and the review after submitting is the
first time it appears.

**Pronunciation** records **16 kHz mono Linear PCM WAV**. This is not a
preference: the backend decodes with `soundfile`, which has no AAC support, and
`AVAudioRecorder` defaults to m4a. Anything else produces an upload the server
cannot read. A live level meter shows the microphone is hearing something,
because a child too far from the phone otherwise records silence and only learns
after the server rejects it.

The example uses the device `ar-SA` voice with the **vowelled** text the backend
supplies, so the synthesiser says the letter's sound ("ba") rather than its
alphabet name ("bāʾ") — a child imitating the name learns the wrong thing. Arabic
speech is a downloadable voice on some devices; when it is absent the screen says
so instead of playing nothing.

**Handwriting** always encodes **JPEG**. iOS captures HEIC and OpenCV cannot read
it, so the conversion happens before anything leaves the device rather than
failing at the server with an error a child cannot act on. Images are downscaled
to 1280px: the model consumes a 32×32 canvas, so a 12-megapixel photo is wasted
bandwidth. The screen states what makes a good photo up front, because the
backend's rejection band refuses blank pages and busy backgrounds.

**Story** loads the topic and character allowlists **from the server**. A
hardcoded copy would drift and start offering choices that fail on submit — and
those values are interpolated into the story prompt, which is why the server
constrains them.

**Game** decides nothing about correctness. It sends the child's selection and
renders the verdict; the final score is the server's count of rows it recorded,
not a tally the screen kept. A test answers one of two questions correctly, has
the server report 2/2, and asserts the screen shows the server's number.
Achievements unlocked at completion are surfaced immediately — the backend
evaluates them there for exactly this.

## Nothing is stored

Voice recordings are written to a temporary file, read once, and deleted —
whether or not the upload succeeded. Handwriting photos are held in memory and
released after upload. Neither is kept on the device or the server.

Microphone and camera permission strings say so explicitly, and are requested
only when the child opens the activity that needs them.

## Verification

| | |
|---|---|
| Swift typecheck | 58 files |
| Swift logic | 190 checks |
| Backend tests | 295 |
| API contract | 19/19 paths |
| SQL and RLS | all checks |

The six view models are each driven through the real `AneesAPI` over intercepted
HTTP, so request shape, encoding, decoding, and error mapping run for real —
only the network is faked.
