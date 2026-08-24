# مقيم الخط — handwriting (Phase 10)

`POST /api/v1/handwriting/evaluate` — multipart: `child_id`, `target_letter`, `image`.

## The evaluator is imported, not rewritten

`Handwriting Enhancer/evaluator.py` is 1,291 documented lines with a trained
model beside it. `app/ml/handwriting.py` loads it **by path** and uses
`preprocess_image`, `_score_tensor`, `_grade`, `ARABIC_LETTERS`, `LETTER_DOTS`,
and `CONFUSION_GROUPS` directly. Improvements to the original flow through.

By path because the directory name contains a space, which makes it unimportable
as a package — and renaming it would rewrite history the audit deliberately left
alone.

## Running without TensorFlow

**TensorFlow publishes no wheels for Python 3.14**, which the backend runs on.

Rather than pin the whole service to an older Python, the trained
`arabic_handwriting_model.h5` is loaded by **Keras 3 on its PyTorch backend**:

- same Keras version that saved the file (3.15.1)
- same weights, same 820,541 parameters, same 29-class output
- only the numerical backend differs, and torch is already a dependency for the
  pronunciation model

Nothing about the model is rewritten or reconverted.

This worked because the evaluator's author had already guarded the TensorFlow
import defensively, so "the purely image-processing parts still work on a machine
without TensorFlow". `_TF_OK` is `False` at runtime and the module imports fine.

`KERAS_BACKEND=torch` must be set before Keras is first imported in the process;
`HandwritingModel._load_keras()` does that and warns if it was too late.

## The rejection band

The classifier is **closed-set**: 29 outputs, no "unknown" class, and it is
*confident* about things that are not letters. Measured on this model:

| Input | Prediction |
|---|---|
| blank page | ن at 68% |
| random noise | ق at 96% |

A child who photographs their thumb would be told they wrote ن.

So the input is screened before classification, by how much of the preprocessed
32×32 canvas carries ink. Measured over 200 glyphs from the project's own
`preprocessed_32.npz`:

| Input | Ink fraction |
|---|---|
| **real glyphs** | **0.008 – 0.107** (median 0.029) |
| blank page | 0.000 |
| solid dark | 0.000 |
| over-thick stroke | 0.204 |
| random noise | 0.343 |

The accepted band is `0.005 – 0.15`: every real glyph passes, all four failure
cases are refused with guidance a child can act on ("صوّر الحرف على ورقة بيضاء").

This is the handwriting equivalent of the pronunciation model's `Unknown` class,
which this one lacks.

## The client must send JPEG or PNG

OpenCV cannot decode **HEIC**, which is what iOS captures by default. The client
converts before upload — `UIImage.jpegData(compressionQuality:)` is enough.

An undecodable image returns `unusable_image` with the expected format in
`details`.

## Feedback

Tiers are the evaluator's own (`_grade`: ≥85 excellent, ≥65 good, else needs
work). What is added is the distinction between two very different mistakes,
using the evaluator's `CONFUSION_GROUPS`:

| Situation | Advice |
|---|---|
| Excellent | `أحسنت! حرف ب واضح وجميل 🌟` |
| Good | tidy up, sit it on the line, check the dots |
| Misread as a **same-family** letter (ب read as ت) | **"راجع النقاط"** — the shape was right, the dots were not |
| Misread as a **different-family** letter (ب read as م) | start from the right, one stroke, dots last |

That distinction is the whole lesson. ب and ت are the same skeleton with
different dots; collapsing both cases into "try again" throws away the only
useful thing the model knew.

Dot descriptions come from the evaluator's `LETTER_DOTS`, translated to Arabic in
`DOTS_AR` and keyed by letter rather than index so the two cannot drift out of
alignment.

Nothing says "wrong" or "failed" — a test asserts it.

## Photographs are not stored

`handwriting_attempts` keeps the score, tier, and metrics. `image_path` stays
null.

A child photographing their homework may capture more than their homework.
Retaining those images is a decision with a policy behind it, not a side effect
of building the feature — the same reasoning as the pronunciation recordings.

## Loading

Off by default, like the pronunciation model:

```bash
HANDWRITING_MODEL_ENABLED=true uvicorn app.main:app
```

Loads in well under a second once the file is on disk. `/ready` reports
`handwriting_model: disabled | ok | unavailable`, and an unloaded model does not
make the service unready — the other endpoints are unaffected.

## Accuracy, unmeasured

The repository contains `confusion_matrix.png` and `training_history.png` from
the original training run, but no reported test accuracy in a form this phase
could verify, and no evaluation against **photographs** as opposed to dataset
rows.

The gap matters. The model was trained on Hijja, a dataset of clean scanned
glyphs. A phone photo of a child's exercise book has shadows, ruled lines, page
curvature, and a pencil rather than a pen. `preprocess_image` was written
specifically to normalise a photo toward a dataset glyph, and its author
documented measuring that binarising the dataset rows instead cost half the
accuracy — so the direction was chosen deliberately. But how well it holds on
real photographs is not established here.

Worth measuring in Phase 19 with photographs of actual children's writing before
this ships.
