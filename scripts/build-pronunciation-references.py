#!/usr/bin/env python3
"""Builds the 28 Arabic-letter reference clips, once, offline.

## Read this before running it

`notebooks/improve_pronounciation.ipynb` downloads a Noorani Qaida recitation
from YouTube **at runtime** and cuts it into per-letter clips. That cannot ship:

- **Reliability.** A production request would depend on YouTube being reachable
  and on `yt-dlp` still matching their player. Neither is a dependency an
  endpoint should have.
- **Licensing.** This is the part that needs a decision, not a script. The audio
  is someone else's recording. Extracting it for local experimentation is one
  thing; redistributing it inside an App Store app is a different question, and
  it is the team's to answer — not something to settle by committing 10 MB of
  audio to the repository.

This script exists so the extraction can be done once, deliberately, by someone
who has made that call. It is **not** wired into the backend and nothing imports
it.

## The alternative worth considering first

iOS can pronounce Arabic letters on device with `AVSpeechSynthesizer` and an
`ar-SA` voice. No download, no assets, no licensing question. The trade-off is
pedagogical: a Qaida reciter demonstrates makhraj — where in the mouth the sound
is formed — and a TTS voice does not. For letters children confuse by place of
articulation (ح/ه, س/ص, ت/ط) that difference is the whole lesson.

A reasonable middle path is TTS now, curated recordings later for the letters
that need them.

The backend supports both: `/pronunciation/reference/{letter}` returns a stored
clip when one exists and tells the client to fall back to on-device speech when
it does not.

## Requirements

    brew install ffmpeg
    pip install yt-dlp

## Usage

    python scripts/build-pronunciation-references.py --out backend/assets/pronunciation

Then upload the folder to Supabase Storage and set PRONUNCIATION_ASSETS_BUCKET.
"""

from __future__ import annotations

import argparse
import pathlib
import shutil
import subprocess
import sys

# Approved timestamps, copied verbatim from the notebook's `letter_clips`.
# Reviewed by the team against the source recording; do not adjust casually.
LETTER_CLIPS: dict[str, tuple[int, int]] = {
    "ا": (34, 36), "ب": (36, 38), "ت": (38, 40), "ث": (40, 43),
    "ج": (43, 45), "ح": (45, 48), "خ": (48, 50), "د": (50, 53),
    "ذ": (53, 55), "ر": (55, 58), "ز": (58, 60), "س": (60, 63),
    "ش": (63, 66), "ص": (66, 69), "ض": (70, 72), "ط": (72, 75),
    "ظ": (75, 77), "ع": (77, 79), "غ": (80, 82), "ف": (83, 85),
    "ق": (85, 88), "ك": (88, 90), "ل": (90, 93), "م": (93, 96),
    "ن": (96, 98), "و": (98, 100), "ه": (101, 103), "ي": (105, 108),
}

VIDEO_URL = "https://youtu.be/wO2DRVC-g9w"


def require(tool: str) -> None:
    if shutil.which(tool) is None:
        sys.exit(f"{tool} not found. See the module docstring for setup.")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=pathlib.Path, required=True)
    parser.add_argument(
        "--source",
        type=pathlib.Path,
        help="A local audio file to cut instead of downloading.",
    )
    parser.add_argument(
        "--i-have-cleared-the-licensing",
        action="store_true",
        help="Required. Confirms someone decided this audio may be redistributed.",
    )
    args = parser.parse_args()

    if not args.i_have_cleared_the_licensing:
        sys.exit(
            "Refusing to run.\n\n"
            "This extracts audio from a third-party recording. Pass\n"
            "--i-have-cleared-the-licensing once the team has decided that\n"
            "redistributing it inside the app is acceptable.\n"
        )

    require("ffmpeg")
    args.out.mkdir(parents=True, exist_ok=True)

    source = args.source
    if source is None:
        require("yt-dlp")
        source = args.out / "_full.wav"
        print(f"downloading {VIDEO_URL} ...")
        subprocess.run(
            ["yt-dlp", "-x", "--audio-format", "wav", "--audio-quality", "0",
             "-o", str(source), "--force-overwrites", VIDEO_URL],
            check=True,
        )

    for letter, (start, end) in LETTER_CLIPS.items():
        destination = args.out / f"{letter}.wav"
        subprocess.run(
            ["ffmpeg", "-y", "-loglevel", "error",
             "-i", str(source),
             "-ss", str(start), "-to", str(end),
             # 16 kHz mono, matching what the model consumes, so the reference
             # and the child's recording are in the same format.
             "-ac", "1", "-ar", "16000",
             str(destination)],
            check=True,
        )
        print(f"  {letter} → {destination.name}")

    print(f"\n{len(LETTER_CLIPS)} clips written to {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
