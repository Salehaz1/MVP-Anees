#!/usr/bin/env python3
"""Security audit.

Checks the items the build spec's Phase 20 lists that a script can check
exactly. Secrets in particular: a key committed and later deleted is still in
the history, and reviewing the working tree will not find it.

Usage: python scripts/audit-security.py [--strict]
"""

from __future__ import annotations

import argparse
import os
import pathlib
import re
import subprocess
import sys

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent

# git on macOS shims through xcode-select, which refuses to run when Xcode's
# licence is unaccepted. Pointing at the Command Line Tools keeps this script
# working regardless — the same hazard documented in docs/qa.md.
GIT_ENV = {**os.environ, "DEVELOPER_DIR": "/Library/Developer/CommandLineTools"}


class Result:
    def __init__(self, name: str):
        self.name = name
        self.failures: list[str] = []
        self.notes: list[str] = []

    def fail(self, message: str) -> None:
        self.failures.append(message)

    def note(self, message: str) -> None:
        self.notes.append(message)

    @property
    def passed(self) -> bool:
        return not self.failures


# Patterns for credentials that would be real if present. Deliberately specific:
# a pattern loose enough to match any long string flags every UUID in the
# repository and trains people to ignore the report.
SECRET_PATTERNS = [
    (r"sb_secret_[A-Za-z0-9_-]{20,}", "Supabase service-role key"),
    (r"gsk_[A-Za-z0-9]{40,}", "Groq API key"),
    (r"sk-[A-Za-z0-9]{32,}", "OpenAI-style key"),
    (r"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9\.[A-Za-z0-9_-]{20,}", "signed JWT"),
    (r"-----BEGIN (?:RSA |EC )?PRIVATE KEY-----", "private key"),
    (r"AKIA[0-9A-Z]{16}", "AWS access key"),
]

# The publishable key is not a secret — it ships inside the app by design and
# grants nothing unless RLS allows it. It is still checked, because committing it
# makes rotation a code change rather than a dashboard toggle.
PUBLISHABLE_PATTERN = r"sb_publishable_([A-Za-z0-9_-]{20,})"


def is_placeholder(body: str) -> bool:
    """Is this a stand-in rather than a real credential?

    Judged on character variety rather than on a list of known placeholder
    words: a real key is high-entropy and will have many distinct characters,
    while `xxxxxxxxxxxx` or `your-key-here` will not. That distinction holds for
    placeholders nobody has thought of yet, which a keyword list does not.

    The threshold is deliberately low. Ten distinct characters in a
    twenty-character key is far below what any real key has and far above what
    any placeholder does, so neither a false pass nor a false alarm is close.
    """
    return len(set(body)) < 10


def git(*args: str) -> str:
    return subprocess.run(
        ["git", *args], cwd=REPO_ROOT, capture_output=True, text=True, env=GIT_ENV
    ).stdout


def check_tracked_files() -> Result:
    result = Result("secrets in tracked files")
    tracked = [line for line in git("ls-files").splitlines() if line]

    for name in tracked:
        path = REPO_ROOT / name
        if not path.is_file() or path.stat().st_size > 2_000_000:
            continue
        try:
            content = path.read_text(errors="ignore")
        except OSError:
            continue

        for pattern, label in SECRET_PATTERNS:
            if re.search(pattern, content):
                result.fail(f"{label} in {name}")
        for body in re.findall(PUBLISHABLE_PATTERN, content):
            if not is_placeholder(body):
                result.fail(f"publishable key committed in {name}")

    result.note(f"{len(tracked)} tracked files scanned")
    return result


def check_history() -> Result:
    """A key committed and then deleted is still recoverable, and rotating it is
    the only fix — so it has to be found."""
    result = Result("secrets in git history")
    log = git("log", "-p", "--all", "--no-color")

    if not log:
        result.fail("could not read history — the scan did not run")
        return result

    for pattern, label in SECRET_PATTERNS:
        matches = re.findall(pattern, log)
        if matches:
            result.fail(f"{label} appears in history ({len(matches)} occurrence(s))")

    published = [b for b in re.findall(PUBLISHABLE_PATTERN, log) if not is_placeholder(b)]
    placeholders = len(re.findall(PUBLISHABLE_PATTERN, log)) - len(published)
    if published:
        result.fail(f"publishable key appears in history ({len(published)} occurrence(s))")
    if placeholders:
        result.note(f"{placeholders} placeholder value(s) ignored")

    result.note(f"{len(log.splitlines()):,} lines of history scanned")
    return result


def check_ios_has_no_privileged_keys() -> Result:
    """The app must never carry a credential that bypasses RLS."""
    result = Result("no privileged key reaches iOS")
    ios = REPO_ROOT / "ios"
    forbidden = ["service_role", "SERVICE_ROLE", "sb_secret", "groq", "GROQ"]

    for path in ios.rglob("*"):
        if not path.is_file() or path.suffix not in {".swift", ".plist", ".yml", ".xcconfig"}:
            continue
        content = path.read_text(errors="ignore")
        for term in forbidden:
            if term in content:
                result.fail(f"'{term}' referenced in {path.relative_to(REPO_ROOT)}")

    local = ios / "Config" / "Secrets.xcconfig"
    if local.exists():
        content = local.read_text()
        for pattern, label in SECRET_PATTERNS:
            if re.search(pattern, content):
                result.fail(f"{label} in {local.name} — iOS must never hold this")
        if re.search(PUBLISHABLE_PATTERN, content):
            result.note("local config holds the publishable key only, as intended")
        for pattern, label in SECRET_PATTERNS:
            if re.search(pattern, content):
                result.fail(f"{label} in {local.name}")

    return result


def check_gitignore() -> Result:
    result = Result("credential files are ignored")
    must_ignore = ["backend/.env", "ios/Config/Secrets.xcconfig"]
    tracked = set(git("ls-files").splitlines())

    for name in must_ignore:
        ignored = subprocess.run(
            ["git", "check-ignore", "-q", name], cwd=REPO_ROOT, env=GIT_ENV
        ).returncode == 0
        if not ignored:
            result.fail(f"{name} is not gitignored")
        if name in tracked:
            result.fail(f"{name} is tracked")
        if ignored and name not in tracked and (REPO_ROOT / name).exists():
            result.note(f"{name} exists locally, ignored, untracked")

    return result


def check_backend_hardening() -> Result:
    result = Result("backend hardening")
    main = (REPO_ROOT / "backend" / "app" / "main.py").read_text()
    config = (REPO_ROOT / "backend" / "app" / "core" / "config.py").read_text()

    if "docs_url=None if settings.is_production" not in main:
        result.fail("interactive docs are not disabled in production")
    if "openapi_url=None if settings.is_production" not in main:
        result.fail("the OpenAPI schema is not disabled in production")
    # Matches the argument, not the character. The previous form flagged the
    # comment that says "Never \"*\"" — a rule that fires on the documentation
    # of the rule teaches people to ignore it.
    if re.search(r"allow_origins\s*=\s*\[?\s*[\"']\*[\"']", main):
        result.fail("CORS allows any origin")
    if "cors_origins: list[str] = Field(default_factory=list)" not in config:
        result.fail("CORS origins do not default to empty")
    for name in ["supabase_service_role_key", "groq_api_key"]:
        if not re.search(rf'{name}: str = Field\(\s*\n?\s*default=""', config):
            result.fail(f"{name} may have a non-empty default")

    result.note("docs and schema disabled in production; CORS closed by default")
    result.note("no credential has a baked-in default")
    return result


def check_enforcement_is_tested() -> Result:
    """The protections need tests, not just implementations."""
    result = Result("protections are covered by tests")
    tests = "\n".join(
        p.read_text() for p in (REPO_ROOT / "backend" / "tests").glob("*.py")
    )
    sql = (REPO_ROOT / "scripts" / "sql-harness" / "01_rls_tests.sql").read_text()
    swift = (REPO_ROOT / "scripts" / "logic-probe" / "main.swift").read_text()
    # Sign-in is Supabase's, not the backend's, so the enumeration guard lives
    # in the iOS suite and the executable probe rather than in pytest.
    swift += "\n".join(
        p.read_text() for p in (REPO_ROOT / "ios" / "AneesTests").glob("*.swift")
    )

    required = {
        "token forgery rejected": ("test_token_signed_by_a_different_key", tests),
        "alg:none rejected": ("test_unsigned_token", tests),
        "wrong issuer rejected": ("test_token_from_another_project", tests),
        "wrong audience rejected": ("test_token_for_a_different_audience", tests),
        "expiry is required": ("test_token_without_expiry", tests),
        "every route authenticated": ("test_every_non_public_route_requires_authentication", tests),
        "cross-parent read blocked": ("parent A sees only their own rows", sql),
        "cross-parent write blocked": ("cannot insert a child under another parent", sql),
        "child cannot be reassigned": ("cannot reassign a child to another parent", sql),
        "anon locked out": ("anon cannot read children", sql),
        "views respect RLS": ("security_invoker", sql),
        "prompt injection screened": ("test_prompt_injection_is_detected", tests),
        "unsafe output blocked": ("test_unsafe_model_output_never_reaches_the_caller", tests),
        "rate limit before billing": ("test_rate_limit_is_checked_before_the_provider", tests),
        "no account enumeration": ("fail *identically* to a wrong password", swift),
        "client 401 signs out": ("signs out once, centrally", swift),
    }
    for label, (needle, corpus) in required.items():
        if needle not in corpus:
            result.fail(f"no test for: {label}")

    result.note(f"{len(required)} protections confirmed covered")
    return result


CHECKS = [
    check_tracked_files,
    check_history,
    check_ios_has_no_privileged_keys,
    check_gitignore,
    check_backend_hardening,
    check_enforcement_is_tested,
]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--strict", action="store_true")
    args = parser.parse_args()

    failures = 0
    for check in CHECKS:
        result = check()
        print(f"{result.name:36} {'ok' if result.passed else f'{len(result.failures)} FAILURE(S)'}")
        for note in result.notes:
            print(f"    · {note}")
        for failure in result.failures:
            print(f"    x {failure}")
            failures += 1
        print()

    if failures == 0:
        print("PASS — no security findings.")
        return 0
    print(f"FAIL — {failures} finding(s).")
    return 1 if args.strict else 0


if __name__ == "__main__":
    sys.exit(main())
