"""محسن النطق must stay identical to the original.

`src/pronunciation.py` is the team's evaluator. The backend does not import it:
that module builds the model eagerly in `__init__`, loads audio from a file
path rather than the bytes an upload arrives as, and carries none of the guards
a public endpoint needs — a duration ceiling, a silence check, and Arabic
messages a child can act on.

So `app/ml/pronunciation.py` runs the same steps with those guards around them,
and this fails when the two have diverged. Same treatment as the writing and
game prompts: a copy is allowed, drifting is not.

What is checked is what can actually drift and change a score: the model id,
the label table, and the preprocessing steps.
"""

from __future__ import annotations

import ast
import pathlib

import pytest

from app.ml.pronunciation import LETTER_BY_LABEL, MODEL_ID

REPO_ROOT = pathlib.Path(__file__).resolve().parents[2]
ORIGINAL = REPO_ROOT / "src" / "pronunciation.py"

pytestmark = pytest.mark.skipif(
    not ORIGINAL.exists(), reason="original module not present"
)


def _module() -> ast.Module:
    return ast.parse(ORIGINAL.read_text(encoding="utf-8"))


def _assignment(name: str):
    """Reads a module-level constant without importing the file.

    Importing it would pull in torch, transformers and librosa for a test about
    a dictionary.
    """
    for node in _module().body:
        if isinstance(node, ast.Assign):
            for target in node.targets:
                if isinstance(target, ast.Name) and target.id == name:
                    return ast.literal_eval(node.value)
    raise AssertionError(f"{name} not found in {ORIGINAL}")


def test_the_model_is_the_one_the_team_chose():
    assert MODEL_ID == _assignment("MODEL")


def test_the_label_table_has_not_drifted():
    """A wrong entry here scores a child against a different letter."""
    original = _assignment("LABEL_TO_LETTER")

    assert LETTER_BY_LABEL == original, (
        "app/ml/pronunciation.py's LETTER_BY_LABEL has drifted from "
        "src/pronunciation.py's LABEL_TO_LETTER"
    )
    assert len(original) == 29, "28 letters plus Unknown"


def test_the_preprocessing_steps_match():
    """Mono, trim at top_db=25, peak-normalise, resample to 16 kHz.

    The trim threshold is the one that matters: raising it clips the start of a
    child's letter, lowering it leaves room tone in and drags confidence down on
    a good attempt.
    """
    source = ORIGINAL.read_text(encoding="utf-8")
    ours = (REPO_ROOT / "backend" / "app" / "ml" / "pronunciation.py").read_text(
        encoding="utf-8"
    )

    for step in ("top_db=25", "np.mean(audio, axis=1)", "librosa.resample"):
        assert step in source, f"{step} missing from the original"
        assert step in ours, f"{step} missing from the backend's copy"

    assert _assignment("TARGET_SR") == 16000
    assert "16_000" in ours or "16000" in ours
