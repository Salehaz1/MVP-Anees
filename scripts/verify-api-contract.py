#!/usr/bin/env python3
"""Checks the iOS client calls paths the backend actually serves.

A typo in a Swift path string is invisible to both test suites: the backend
tests never see the client, and the client tests never see the backend. It shows
up as a 404 in the app, usually on a device, usually late.

This extracts every endpoint the Swift client builds and compares it against the
live OpenAPI schema, in both directions — a path the client invents, and a route
the backend serves that no client reaches.

Usage: python scripts/verify-api-contract.py
"""

from __future__ import annotations

import pathlib
import re
import sys

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
# Every file of the client: endpoint groups live in their own files
# (AneesAPISubscription.swift, …), all extending the same actor.
CLIENT_DIR = REPO_ROOT / "ios" / "Anees" / "Services" / "API"

# Routes the client legitimately does not call. Each needs a reason.
CLIENT_EXEMPT = {
    "/api/v1/ready": "orchestrator probe, not an app call",
    "/api/v1/auth/me": "reserved for token validation; the app trusts its session",
    "/api/v1/apple/notifications": "called by Apple's servers, never by the app",
}

# Swift interpolation -> the OpenAPI parameter it stands in for.
INTERPOLATION = {
    "stories/\\(storyId)/favorite": "stories/{story_id}/favorite",
    "pronunciation/reference/\\(encoded)": "pronunciation/reference/{letter}",
    "progress/child/\\(childId)": "progress/child/{child_id}",
}


def swift_paths() -> set[str]:
    source = "\n".join(p.read_text() for p in sorted(CLIENT_DIR.glob("*.swift")))
    found: set[str] = set()

    for match in re.finditer(
        r'\b(?:try await )?(?:get|post|upload)\(\s*"([^"]+)"', source
    ):
        path = match.group(1)
        path = INTERPOLATION.get(path, path)
        if "\\(" in path:
            raise SystemExit(
                f"unmapped interpolation in {path!r} — add it to INTERPOLATION"
            )
        found.add(f"/api/v1/{path}")

    return found


def server_paths() -> set[str]:
    sys.path.insert(0, str(REPO_ROOT / "backend"))
    from app.main import create_app

    return set(create_app().openapi()["paths"])


def main() -> int:
    client = swift_paths()
    server = server_paths()

    print(f"iOS client calls {len(client)} endpoints")
    print(f"backend serves   {len(server)} endpoints\n")

    invented = sorted(client - server)
    unreached = sorted(server - client - set(CLIENT_EXEMPT))

    for path in invented:
        print(f"  MISSING  the client calls {path}, which the backend does not serve")

    for path in unreached:
        print(f"  UNUSED   the backend serves {path}, which no client method reaches")

    for path, reason in sorted(CLIENT_EXEMPT.items()):
        if path in server:
            print(f"  exempt   {path} — {reason}")

    print()
    if invented or unreached:
        print(f"FAIL — {len(invented)} missing, {len(unreached)} unreached.")
        return 1

    print(f"PASS — all {len(client)} client calls match a served route.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
