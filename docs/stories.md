# اصنع قصتك — story creation, and مكتبتي — the library (Phase 12)

| | |
|---|---|
| `GET /stories/topics` | the eight values |
| `GET /stories/characters` | the heroes a child can pick |
| `POST /stories` | create one |
| `GET /stories?child_id=…&favorites_only=` | مكتبتي |
| `POST /stories/{id}/favorite?child_id=…` | toggle |

## One implementation, two features

A reading passage *is* a story: same prompt, same retrieval, same grounding and
levelling. The only difference is who picks the character and whether the child
keeps it.

So `StoryService` owns composition and `ReadingService` delegates to it. Phase 11
had its own copy; that copy is gone. A fix to grounding or levelling now reaches
both features instead of one — and the 202 Phase 11 tests passing unchanged
after the refactor is what says the two really were the same thing.

## The character allowlist is a safety boundary

`CHARACTERS` is a fixed list, and that is not a convenience.

The character string is interpolated straight into the story prompt, and that
prompt is sent with `screen_input=False` — deliberately, because it legitimately
contains instruction phrasing that the injection screen would flag. Free-text
character input would therefore be an unscreened channel into the prompt, from a
field a child types into.

The allowlist is what makes disabling that screen safe. Same for `topic`, which
must be one of the eight the retrieval corpus is built around — an arbitrary
topic would retrieve nothing useful *and* be untrusted input heading for a
prompt.

A rejected choice never reaches the model; a test asserts the provider was not
called.

فهد is absent from the list on purpose. The original prompt spends a line
warning against names a child could read as an animal rather than a person, and
offering it as a character would walk straight into the ambiguity that line
exists to avoid.

## Favouriting reads before it writes

The new value is derived from what is stored, not sent by the client. Two rapid
taps cannot leave the flag inverted relative to what the child is looking at.

## Verified live

Child picked **سلحفاة** and **التعاون**, at intermediate level:

> **جسر الصداقة** — في صباحٍ مشمسٍ اجتمعت الحيوانات الصغيرة في حديقةٍ خضراء.
> سمعوا أن جسرًا قد انكسر فوق جدولٍ صغير يعيق مرورهم. قررت السلحفاة مريم أن
> تقودهم لإصلاح الجسر… تعلمت مريم أن التعاون يسرّع الإنجاز ويقوّي الصداقات.

Ten sentences, matching the intermediate guidance. The chosen character is the
protagonist. The topic is the moral, not decoration.

Glossary, after grounding and the corpus-frequency filter:

> خضراء · جدولٍ · يعيق · دعامةً · متينةً · تثبيت

Six entries, every one a word a child plausibly needs. Compare Phase 11's
unfiltered run, which returned fourteen including الأرض and صديقه. The filter
is doing real work.

The Arabic here is also cleaner than the beginner passage in Phase 11 — longer
levels seem to give the model more room to stay grammatical. Not measured, just
observed across two samples; the note in docs/reading.md about checking
generated grammar in Phase 19 still stands.

## Library scope

`GET /stories` returns the newest 50. Pagination is not implemented — a child
producing more than fifty stories is a good problem and not this phase's. RLS
scopes the query regardless of what `child_id` is passed, and `owned_child`
turns a mismatch into an explicit 403 rather than a silently empty list.
