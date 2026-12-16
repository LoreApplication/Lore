#!/usr/bin/env python3
"""Writes the bug sweep's report (Markdown) from one run's outputs.

Used by .github/workflows/bug-sweep.yml. Reads:
  - core.log: `swift test` output for LoreCore;
  - TestResults.xcresult: the app tests (via `xcrun xcresulttool`, when it exists);
  - crash-reports/: LoreApp crash reports written during the run;
and the outcome of each step from the environment (CORE, BUILD, APP, SHOTS, CRASHES: the
GitHub step outcomes success / failure / skipped).

Usage: bug-sweep-report.py <output.md>
Exits 0 always: the workflow's last step decides whether the job fails.
"""

import json
import os
import re
import subprocess
import sys
from pathlib import Path

MAX_LINES = 60


def outcome(name):
    return os.environ.get(name, "") or "not run"


def core_failures(log_path):
    """Failing test lines from `swift test` (XCTest and Swift Testing) and compile errors."""
    try:
        text = Path(log_path).read_text(errors="replace")
    except OSError:
        return ["(no LoreCore log)"]
    lines = []
    for line in text.splitlines():
        if (re.search(r"Test Case '.*' failed", line)
                or re.search(r"\berror:", line)
                or ("✘" in line and ("failed" in line or "issue" in line))):
            line = line.strip()
            if line not in lines:
                lines.append(line)
    return lines


def app_summary(xcresult):
    """(counts line, failures) from the xcresult's summary, or (None, [message])."""
    if not Path(xcresult).exists():
        return None, ["(no TestResults.xcresult: the app build or test step did not produce one)"]
    try:
        out = subprocess.run(
            ["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", xcresult],
            check=True, capture_output=True, text=True, timeout=300,
        ).stdout
        data = json.loads(out)
    except (subprocess.SubprocessError, OSError, ValueError) as err:
        return None, [f"(could not read the xcresult summary: {err})"]
    counts = (f"{data.get('passedTests', '?')} passed, {data.get('failedTests', '?')} failed, "
              f"{data.get('skippedTests', '?')} skipped of {data.get('totalTestCount', '?')}")
    failures = []
    for f in data.get("testFailures", []) or []:
        target = f.get("targetName", "")
        name = f.get("testIdentifierString") or f.get("testName", "?")
        reason = (f.get("failureText") or "").strip().splitlines()
        reason = reason[0] if reason else ""
        failures.append(f"{target}/{name}: {reason}" if target else f"{name}: {reason}")
    return counts, failures


def bullet(lines):
    shown = lines[:MAX_LINES]
    out = [f"- `{line.replace('`', chr(39))}`" for line in shown]
    if len(lines) > MAX_LINES:
        out.append(f"- ... and {len(lines) - MAX_LINES} more (see the run's logs)")
    return out


def main():
    dest = Path(sys.argv[1])
    dest.parent.mkdir(parents=True, exist_ok=True)
    server = os.environ.get("GITHUB_SERVER_URL", "https://github.com")
    repo = os.environ.get("GITHUB_REPOSITORY", "")
    run_id = os.environ.get("GITHUB_RUN_ID", "")
    run_url = f"{server}/{repo}/actions/runs/{run_id}" if repo and run_id else "(local)"
    sha = os.environ.get("GITHUB_SHA", "")[:12]
    ref = os.environ.get("GITHUB_REF_NAME", "")
    event = os.environ.get("GITHUB_EVENT_NAME", "")

    core, build, app, shots, crashes = (outcome(n) for n in ("CORE", "BUILD", "APP", "SHOTS", "CRASHES"))
    crash_files = sorted(p.name for p in Path("crash-reports").glob("*")) if Path("crash-reports").is_dir() else []
    shot_count = len(list(Path("screenshots").rglob("*.png"))) if Path("screenshots").is_dir() else 0

    md = [
        "## Bug sweep",
        "",
        f"Run: {run_url}  ",
        f"Commit: `{sha}` on `{ref}` ({event})",
        "",
        "| Step | Outcome |",
        "| --- | --- |",
        f"| LoreCore logic tests | {core} |",
        f"| App build (Debug, simulator) | {build} |",
        f"| App tests (every testable in the LoreApp scheme) | {app} |",
        f"| Screenshots, every harness screen, standard + XL text | {shots} ({shot_count} PNGs) |",
        f"| No LoreApp crash reports | {crashes} ({len(crash_files)} found) |",
        "",
    ]

    if core != "success":
        md += ["### LoreCore failures", ""] + bullet(core_failures("core.log") or ["(no failing test lines found; see the 'LoreCore logic tests' step log)"]) + [""]

    counts, failures = app_summary("TestResults.xcresult")
    if counts:
        md += [f"App tests: {counts}", ""]
    if app != "success" or failures:
        md += ["### App test failures", ""]
        if build == "failure":
            md += ["- The app did not build: see the 'Build for testing' step log.", ""]
        md += bullet(failures or ["(no failing tests listed; see the 'Run app tests' step log)"]) + [""]

    if shots == "failure":
        md += ["### Screenshots", "", "- The screenshot script failed: see the 'Screenshots' step log.", ""]

    if crash_files:
        md += ["### Crash reports", ""] + bullet(crash_files) + ["", "They are in the `sweep-report` artifact.", ""]

    md += [
        "Artifacts: `TestResults` (xcresult), `screenshots` (`large/` and `accessibility-extra-large/`), "
        "`sweep-report` (this report, logs, crash reports).",
        "",
        f"Download: `gh run download {run_id} -R {repo} -n screenshots -D shots`" if run_id else "",
    ]
    dest.write_text("\n".join(md) + "\n")


if __name__ == "__main__":
    main()
