#!/usr/bin/env python3
"""Bug bash preflight: refuse to run unless every request can only reach a local target.

run-bugbash-sim.sh calls this before it builds anything. It checks that:

1. Under tests the app's Supabase base is the in-memory fake's host, https://lore-test.invalid
   (TestHost in LoreApp/SupabaseAPI.swift), and the live project is only used outside tests.
2. The LoreApp scheme's Test action sets LORE_TEST_HOST=1.
3. The bug bash harness files (#144's fake backend and network guard, and the demo data) exist.
4. Any Supabase URL in the environment, or passed with --target, is local: localhost,
   127.0.0.1 or the fake's host. Never the live project, never any *.supabase.co.

Usage:
    python3 scripts/bugbash/preflight.py                 # check the repo (exit 1 if unsafe)
    python3 scripts/bugbash/preflight.py --target URL    # also check URL is local
    python3 scripts/bugbash/preflight.py --self-test     # this file's own tests
"""

import os
import re
import sys
import unittest
from urllib.parse import urlsplit

LIVE_REF = "uuvmkntzriiwnrqbjdtg"
FAKE_HOST = "lore-test.invalid"
LOCAL_HOSTS = {"localhost", "127.0.0.1", FAKE_HOST}
# Variables someone might set thinking the app reads them. The app reads none of them; if one is
# set it must still be local, so a typo can't point anything at a real project.
URL_ENV_VARS = ("SUPABASE_URL", "LORE_SUPABASE_URL", "API_URL")

HARNESS_FILES = (
    "LoreAppTests/BugBashFakeBackend.swift",
    "LoreAppTests/BugBashNetworkGuard.swift",
    "LoreAppTests/BugBashUI.swift",
    "LoreAppTests/BugBashFlowTests.swift",
    "LoreAppTests/BugBashDemoData.swift",
    "LoreAppTests/BugBashDemoTests.swift",
)


def is_local_url(url):
    """True only for an http(s) URL on this machine or the in-memory fake's host."""
    if not url or LIVE_REF in url.lower() or "supabase.co" in url.lower():
        return False
    try:
        parts = urlsplit(url.strip())
    except ValueError:
        return False
    if parts.scheme not in ("http", "https") or parts.username or parts.password:
        return False
    return (parts.hostname or "").lower() in LOCAL_HOSTS


def repo_problems(root):
    """Everything that makes a bug bash run unsafe or impossible, as plain sentences."""
    problems = []
    api_path = os.path.join(root, "LoreApp", "SupabaseAPI.swift")
    try:
        api = open(api_path, encoding="utf-8").read()
    except OSError:
        return ["LoreApp/SupabaseAPI.swift is missing: run this from the Lore repo."]
    if f'static let supabaseBase = "https://{FAKE_HOST}"' not in api:
        problems.append("SupabaseAPI.swift has no TestHost base of https://lore-test.invalid, so the "
                        "test host could talk to the live project.")
    if "private let base = TestHost.isActive ? TestHost.supabaseBase : SupabaseAPI.liveBase" not in api:
        problems.append("SupabaseAPI.base doesn't switch to the fake's host under tests.")
    hardcoded = [m.group(0) for m in re.finditer(r'"https://[a-z0-9]+\.supabase\.co[^"]*"', api)]
    if any(not h.startswith(f'"https://{LIVE_REF}.supabase.co"') for h in hardcoded) or len(hardcoded) > 1:
        problems.append(f"SupabaseAPI.swift names more than the one live base: {hardcoded}")

    scheme_path = os.path.join(root, "LoreApp.xcodeproj", "xcshareddata", "xcschemes", "LoreApp.xcscheme")
    try:
        scheme = open(scheme_path, encoding="utf-8").read()
    except OSError:
        scheme = ""
    test_action = scheme.split("<TestAction", 1)[-1].split("</TestAction>", 1)[0] if "<TestAction" in scheme else ""
    if not re.search(r'key = "LORE_TEST_HOST"\s*value = "1"\s*isEnabled = "YES"', test_action):
        problems.append("The LoreApp scheme's Test action doesn't set LORE_TEST_HOST=1.")

    for rel in HARNESS_FILES:
        if not os.path.isfile(os.path.join(root, rel)):
            problems.append(f"{rel} is missing (the bug bash harness from PR #144 plus the demo data).")
    return problems


def env_problems(env):
    out = []
    for name in URL_ENV_VARS:
        value = env.get(name)
        if value and not is_local_url(value):
            out.append(f"${name} is {value!r}, which isn't local. Unset it: the bug bash never talks "
                       "to a hosted Supabase project.")
    return out


def main(argv):
    if "--self-test" in argv:
        suite = unittest.defaultTestLoader.loadTestsFromTestCase(PreflightTests)
        result = unittest.TextTestRunner(verbosity=1).run(suite)
        return 0 if result.wasSuccessful() else 1
    root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
    problems = repo_problems(root) + env_problems(os.environ)
    if "--target" in argv:
        i = argv.index("--target")
        target = argv[i + 1] if i + 1 < len(argv) else ""
        if not is_local_url(target):
            problems.append(f"--target {target!r} isn't local (localhost, 127.0.0.1 or {FAKE_HOST}).")
    if problems:
        print("Bug bash preflight: REFUSING to run.", file=sys.stderr)
        for p in problems:
            print(f"  - {p}", file=sys.stderr)
        return 1
    print(f"Bug bash preflight: OK. Under tests the app talks only to https://{FAKE_HOST} "
          "(the in-memory fake); nothing can reach the live project.")
    return 0


class PreflightTests(unittest.TestCase):
    def test_local_urls(self):
        for url in ("https://lore-test.invalid", "http://localhost:54321", "http://127.0.0.1:54321/rest/v1",
                    "https://LOCALHOST"):
            self.assertTrue(is_local_url(url), url)

    def test_everything_else_is_refused(self):
        for url in (f"https://{LIVE_REF}.supabase.co", "https://abc.supabase.co", "https://example.com",
                    "http://10.0.0.5:54321", "https://localhost.example.com", "ftp://localhost",
                    f"https://localhost@{LIVE_REF}.supabase.co", "https://user@localhost", "localhost", "", None,
                    f"http://127.0.0.1:54321/?next={LIVE_REF}"):
            self.assertFalse(is_local_url(url), url)

    def test_env_vars_must_be_local(self):
        self.assertEqual(env_problems({}), [])
        self.assertEqual(env_problems({"SUPABASE_URL": "http://127.0.0.1:54321"}), [])
        self.assertEqual(len(env_problems({"SUPABASE_URL": f"https://{LIVE_REF}.supabase.co"})), 1)
        self.assertEqual(len(env_problems({"LORE_SUPABASE_URL": "https://example.com", "API_URL": "x"})), 2)

    def test_this_repo_passes(self):
        root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
        self.assertEqual(repo_problems(root), [])

    def test_a_repo_without_the_test_host_is_refused(self):
        self.assertTrue(repo_problems("/nonexistent-lore-repo"))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
