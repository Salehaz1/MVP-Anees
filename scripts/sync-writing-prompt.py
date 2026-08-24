#!/usr/bin/env python3
"""Re-extracts the writing-corrector prompt from src/spell_checker.py.

The prompt lives in two places on purpose. `src/spell_checker.py` is the
original, still runnable standalone and still the place the team iterates on it.
The backend needs the same text but must not import that module — it carries a
direct OpenAI client, and Phase 7 requires every model call to go through
`ai_service`.

Copying by hand would drift. This script copies it exactly, and
`backend/tests/test_writing_prompt.py` fails if the two ever diverge.

Usage: python scripts/sync-writing-prompt.py
"""

from __future__ import annotations

import ast
import pathlib
import sys

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCE = REPO_ROOT / "src" / "spell_checker.py"
TARGET = REPO_ROOT / "backend" / "app" / "prompts" / "writing.py"

HEADER = '''"""Prompts for مصحح الكتابة.

`WRITING_SYSTEM_PROMPT` is reproduced **verbatim** from `SpellChecker.SYSTEM_PROMPT`
in `src/spell_checker.py`. It is not a paraphrase and must not be edited by hand —
run `scripts/sync-writing-prompt.py` after changing the original.

It encodes real domain work: five explicitly scoped Arabic error categories,
few-shot examples covering a correct sentence and an unfamiliar proper noun, an
instruction to walk the sentence word by word before reporting, and age-graded
feedback tone. The audit found it to be one of the strongest assets in the
repository, so Phase 8 wraps it rather than rewriting it.

What Phase 8 *does* change is everything around it: the call goes through
`ai_service` instead of a direct OpenAI client, and the response is grounded
against the child's actual text before it is trusted.
"""

WRITING_SYSTEM_PROMPT = '''


def extract_prompt(path: pathlib.Path) -> str:
    tree = ast.parse(path.read_text())
    for node in ast.walk(tree):
        if isinstance(node, ast.ClassDef) and node.name == "SpellChecker":
            for item in node.body:
                if isinstance(item, ast.Assign) and any(
                    getattr(target, "id", None) == "SYSTEM_PROMPT"
                    for target in item.targets
                ):
                    return ast.literal_eval(item.value)
    raise SystemExit(f"SYSTEM_PROMPT not found in {path}")


def main() -> int:
    prompt = extract_prompt(SOURCE)
    TARGET.write_text(HEADER + 'r"""' + prompt + '"""\n')
    print(f"synced {len(prompt)} chars → {TARGET.relative_to(REPO_ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
