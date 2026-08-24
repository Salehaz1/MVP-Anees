# The iOS API client (Phase 14)

`ios/Anees/Services/API/` — three files: the endpoint catalogue, the HTTP
transport, and the response models.

## Two backends, on purpose

The app talks to **Supabase directly** for authentication and child profiles.
GoTrue already implements sign-in correctly, and RLS already scopes child rows;
proxying either through FastAPI would add a hop that enforces nothing new.

It talks to **the Anees backend** for everything involving a model. That is the
build spec's hard rule — the client never reaches an LLM — and it is what keeps
provider keys on the server.

## Configuration

`API_HOST` in `ios/Config/Secrets.xcconfig`, without a scheme (xcconfig treats
`//` as a comment). Unset, it defaults to `http://127.0.0.1:8000`, so a developer
running `uvicorn app.main:app` needs no configuration at all.

**A device build must set it.** `localhost` on an iPhone is the iPhone.

`NSAllowsLocalNetworking` is enabled so ATS permits plain HTTP to loopback during
development. It is scoped to local networking only — every other host still
requires HTTPS, so it cannot weaken the shipped app.

## The token is read, not captured

`AneesAPI` holds a closure that reads the access token from the live session on
each call. Capturing the token at construction would mean a refreshed session
kept using the stale one until something rebuilt the client.

## Errors carry the server's own words

The backend returns `{code, message}` with Arabic written for a parent, and it
knows what actually failed. `APIError.server` surfaces that message rather than
substituting a client-side guess.

Two properties exist because the call sites need different decisions:

- **`isRetryable`** — offline, timeout, 5xx, 429. A "try again" button should
  appear for these and not for a 422.
- **`requiresReauthentication`** — 401. This one has to sign the user out rather
  than offer a retry that will fail identically.

## Cross-language contract checking

```bash
backend/.venv/bin/python scripts/verify-api-contract.py
```

A typo in a Swift path string is invisible to both test suites — the backend
tests never see the client, the client tests never see the backend — and shows
up as a 404 in the app, usually on a device, usually late.

This extracts every path the Swift client builds and compares it against the live
OpenAPI schema in both directions: a path the client invents, and a route the
backend serves that nothing reaches. Currently **17 client calls, all matching**,
with four documented exemptions.

## The home screen

Everything on it comes from the active child in `AppSession`. No hardcoded name
or number survives from the Phase 4 placeholder.

Refreshes on appear and on pull-to-refresh, so finishing an activity and coming
back shows the updated streak. Refresh failures are swallowed: an error banner
over slightly stale numbers would be worse than the stale numbers.

### Two details the mockup could not specify

**The remaining-lessons line is computed, and respects the Arabic dual.** The
mockup shows a fixed "درسان متبقيان". Arabic has a distinct dual form, so a
single number template is wrong: درس واحد / درسان / ثلاثة دروس. And at 100% the
line becomes "أكملت مستواك! 🎉" rather than claiming lessons remain.

**The greeting and the tip vary.** The subtitle follows the hour — a child
opening the app at 9pm gets "وقت قصة قبل النوم؟" rather than a generic prompt.
The tip rotates by day rather than randomly, so reopening the app twice in an
hour shows the same one and it reads as *today's* tip rather than noise.

### Activity cards

All six open a sheet naming the module and stating that its backend is ready and
its screen is not. During a phase-by-phase build that is more useful than a blank
sheet or a dead tap — and every one of those six endpoints is implemented and
reachable through the client already.

## مكتبتي (Phase 15)

`LibraryView` lists what the child has made, with a detail sheet for reading.

**The filter chips are built from the child's own library**, not from the eight
possible topics. Offering a filter that returns nothing is a dead end, and a
child who has only written about الصدق should not face seven empty chips.

The mockup shows "كل القصص · تعليمية · قصص قصيرة · قصص المفضلة". Two of those
describe attributes the data does not carry: nothing marks a story
"educational" — they all are — and "short" is a consequence of the child's level
rather than a category. Topic is offered instead, which is a real attribute the
child chose.

**Filtering happens on device.** The library is capped at fifty, so narrowing
locally is instant and avoids a round trip per chip tap.

**Favouriting is optimistic and rolls back.** The heart responds to the tap
immediately, then reconciles with the server. On failure the change is reverted
rather than left showing a state the server rejected — there is a test for it.

**The detail view is where `AppTypography.readingBody` finally earns its place.**
Long-form Arabic at body size with default leading has stacked harakat colliding
between lines, which is exactly the text a child is trying to decode. The
glossary sits after the story rather than beside it: a child reads first, and a
sidebar of definitions competes for attention — on a phone there is no room for
one anyway.

**Story rows use a tinted glyph, not artwork.** The mockup shows per-story
illustrations; nothing generates them, and one placeholder image repeated down
the list reads worse than a coloured mark.

### Testing the client for real

`scripts/verify-logic.sh` now installs a `URLProtocol` stub and drives the actual
`AneesAPI` through it. URL building, snake_case encoding, decoding, multipart
assembly, and error mapping all execute — only the network is faked. That covers
the layer where a hand-written HTTP client is most likely to be quietly wrong.
