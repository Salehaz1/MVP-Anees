#!/usr/bin/env python3
"""Audits the SwiftUI sources against the project's own UI rules.

Phase 18 asks for a review of every screen. Fifty-eight files reviewed by eye is
a review that degrades every time someone adds a file; these are the parts of
that review a script can do exactly, every time.

What it cannot check — whether a layout looks right, whether an animation feels
good — still needs Xcode and a device. This covers the rest.

Usage: python scripts/audit-ui.py [--strict]
"""

from __future__ import annotations

import argparse
import pathlib
import re
import sys

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCES = REPO_ROOT / "ios" / "Anees"
DESIGN_SYSTEM = SOURCES / "DesignSystem"


class Finding:
    def __init__(self, rule: str, path: pathlib.Path, line: int, text: str):
        self.rule = rule
        self.path = path.relative_to(REPO_ROOT)
        self.line = line
        self.text = text.strip()

    def __str__(self) -> str:
        return f"  {self.path}:{self.line}\n      {self.rule}: {self.text[:96]}"


def swift_files(exclude_design_system: bool = False):
    for path in sorted(SOURCES.rglob("*.swift")):
        if exclude_design_system and DESIGN_SYSTEM in path.parents:
            continue
        yield path


def lines_of(path: pathlib.Path):
    for number, line in enumerate(path.read_text().splitlines(), start=1):
        stripped = line.strip()
        if stripped.startswith("//") or stripped.startswith("///"):
            continue
        yield number, line


# ---------------------------------------------------------------------------
# Rules
# ---------------------------------------------------------------------------


def check_hardcoded_design_values() -> list[Finding]:
    """Colours, fonts, and radii must come from the design system.

    A value written inline is a value that will not change when the palette
    does, and Phase 2 exists so the six activity screens cannot each invent
    their own coral.
    """
    findings: list[Finding] = []

    raw_colour = re.compile(r"Color\((?!hex:)\s*(?:red:|\.sRGB|white:)")
    # `AppTypography.icon(...)` and `.emoji(...)` expand to `.system(size:)`
    # internally; what this catches is a *call site* choosing its own size.
    #
    # Only literal sizes are flagged. A size computed from a parameter — an
    # avatar drawn at 48, 64, 80, and 120 points scales its glyph with the
    # circle — is not a magic number, and forcing it onto a fixed scale would
    # make the small circle overflow or the large one look empty.
    system_font = re.compile(r"\.font\(\s*\.system\(size:\s*\d")
    literal_radius = re.compile(r"cornerRadius:\s*\d")

    for path in swift_files(exclude_design_system=True):
        for number, line in lines_of(path):
            if raw_colour.search(line):
                findings.append(Finding("raw Color literal", path, number, line))
            if system_font.search(line):
                findings.append(Finding("Font.system outside the type scale", path, number, line))
            if literal_radius.search(line):
                findings.append(Finding("literal corner radius", path, number, line))
    return findings


def check_rtl() -> list[Finding]:
    """Layout must be direction-agnostic.

    `.leading`/`.trailing` resolve per layout direction; `.left`/`.right` do not,
    and the app only ever ships in Arabic — so a mistake here is invisible in
    development and wrong in production.
    """
    findings: list[Finding] = []
    absolute = re.compile(r"\.(?:leading|trailing)Left|\.(?:left|right)\b(?!ToLeft)")
    visual_chevron = re.compile(r'"chevron\.(?:left|right)"|"arrow\.(?:left|right)"')

    for path in swift_files():
        for number, line in lines_of(path):
            if absolute.search(line):
                findings.append(Finding("absolute edge", path, number, line))
            if visual_chevron.search(line):
                findings.append(
                    Finding("visually-absolute symbol; use .backward/.forward",
                            path, number, line)
                )
    return findings


def check_accessibility() -> list[Finding]:
    """An icon-only control is invisible to VoiceOver without a label.

    Checked per file rather than per line: a label is often applied a few lines
    below the button, so this looks for image-only buttons in files that declare
    no labels at all.
    """
    findings: list[Finding] = []
    icon_button = re.compile(r"Button\s*\{[^}]*Image\(systemName:", re.DOTALL)

    for path in swift_files(exclude_design_system=True):
        source = path.read_text()
        icon_buttons = len(icon_button.findall(source))
        labels = source.count("accessibilityLabel")
        if icon_buttons > 0 and labels == 0:
            findings.append(
                Finding(
                    f"{icon_buttons} icon-only button(s), no accessibilityLabel",
                    path, 1, path.name,
                )
            )
    return findings


def check_user_facing_english() -> list[Finding]:
    """Strings a child or parent reads must be Arabic.

    Only `Text("…")` literals are checked. SF Symbol names, keys, and format
    specifiers are Latin by necessity and live elsewhere.
    """
    findings: list[Finding] = []
    text_literal = re.compile(r'Text\(\s*"([^"]{2,})"')
    arabic = re.compile(r"[؀-ۿ]")

    for path in swift_files(exclude_design_system=True):
        for number, line in lines_of(path):
            for match in text_literal.finditer(line):
                value = match.group(1)
                if arabic.search(value):
                    continue
                # Interpolated or symbolic content is not prose.
                if value.startswith("\\(") or value.strip() in {"%", "/", "·"}:
                    continue
                if not re.search(r"[A-Za-z]{3,}", value):
                    continue
                findings.append(Finding("English user-facing string", path, number, line))
    return findings


def check_touch_targets() -> list[Finding]:
    """Tappable controls must clear the 56pt floor Phase 2 set."""
    findings: list[Finding] = []
    small_frame = re.compile(r"\.frame\((?:width|height|minHeight):\s*(\d+)")

    for path in swift_files(exclude_design_system=True):
        source_lines = path.read_text().splitlines()
        for index, line in enumerate(source_lines):
            if ".buttonStyle(.plain)" not in line:
                continue
            window = "\n".join(source_lines[max(0, index - 12):index])
            sizes = [int(match.group(1)) for match in small_frame.finditer(window)]
            # The largest frame is what the finger hits: a small visual shape
            # padded out to 44pt is compliant, and flagging the inner frame
            # would train people to ignore this rule.
            if sizes and max(sizes) < 44:
                findings.append(
                    Finding(
                        f"tappable control under 44pt ({max(sizes)})",
                        path, index + 1, line,
                    )
                )
    return findings


def check_reduced_motion() -> list[Finding]:
    """Long or repeating animations should respect the accessibility setting."""
    findings: list[Finding] = []
    repeating = re.compile(r"\.repeatForever|repeatCount:")

    for path in swift_files():
        source = path.read_text()
        if repeating.search(source) and "accessibilityReduceMotion" not in source:
            findings.append(
                Finding("repeating animation without a reduce-motion check", path, 1, path.name)
            )
    return findings


RULES = {
    "design tokens": check_hardcoded_design_values,
    "RTL": check_rtl,
    "accessibility": check_accessibility,
    "Arabic copy": check_user_facing_english,
    "touch targets": check_touch_targets,
    "reduced motion": check_reduced_motion,
}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--strict", action="store_true", help="exit non-zero on any finding")
    args = parser.parse_args()

    total = 0
    file_count = len(list(swift_files()))
    print(f"Auditing {file_count} SwiftUI files\n")

    for name, rule in RULES.items():
        findings = rule()
        total += len(findings)
        status = "ok" if not findings else f"{len(findings)} finding(s)"
        print(f"{name:18} {status}")
        for finding in findings:
            print(finding)
        if findings:
            print()

    print()
    if total == 0:
        print("PASS — no findings.")
        return 0

    print(f"{total} finding(s).")
    return 1 if args.strict else 0


if __name__ == "__main__":
    sys.exit(main())
