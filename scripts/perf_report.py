"""Renders Lore's performance dashboard. Called by scripts/perf-report.sh (see its usage header).

    python3 scripts/perf_report.py <repo root> <test log> <xcresult> <signposts log> <sql log> \
        <config> <test source>

Any input may be an empty string; a metric with no data shows as `--` with status N/A.
Writes docs/perf/dashboard.html and docs/perf/latest.txt. Standard library only.
"""
import datetime
import html
import json
import os
import platform
import re
import statistics
import subprocess
import sys

if len(sys.argv) != 8:
    sys.exit(__doc__)
root, log_path, xcresult, signposts_path, sql_path, config, test_source = sys.argv[1:8]
out_dir = os.path.join(root, "docs", "perf")
notes = []

SECTIONS = [
    ("logic", "LoreCore Logic", "ms per timed iteration, swift test --filter PerformanceTests"),
    ("signpost", "App Signposts", "median ms of PerfSignpost log lines (--signposts)"),
    ("db", "Database Queries", "EXPLAIN ANALYZE Execution Time in ms, local DB (--sql)"),
]
TO_MS = {"s": 1000.0, "seconds": 1000.0, "ms": 1.0, "milliseconds": 1.0}


def read_text(path, what):
    if not path:
        return None
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError as e:
        notes.append(f"{what}: couldn't read {os.path.basename(path)} ({e.strerror})")
        return None


def run(args, timeout=20):
    try:
        r = subprocess.run(args, cwd=root, capture_output=True, text=True, timeout=timeout)
        return r.returncode, r.stdout.strip(), r.stderr.strip()
    except (OSError, subprocess.TimeoutExpired) as e:
        return -1, "", str(e)


def source_name(path):
    """File name only, so the dashboard never shows a home folder path."""
    return os.path.basename(path.rstrip("/")) if path else "--"


def metric_name(test):
    """testRankInsert_200 or testRankInsert_200() -> rankInsert_200"""
    name = test.strip().removesuffix("()")
    name = name[4:] if name.startswith("test") else name
    return name[:1].lower() + name[1:]


# ---- budgets -------------------------------------------------------------------------------
budgets = {key: [] for key, _, _ in SECTIONS}
for n, raw in enumerate((read_text(os.path.join(out_dir, "budgets.txt"), "budgets") or "").splitlines(), 1):
    line = raw.split("#", 1)[0].strip()
    if not line:
        continue
    parts = line.split()
    try:
        if len(parts) != 3 or parts[0] not in budgets:
            raise ValueError
        budgets[parts[0]].append((parts[1], float(parts[2])))
    except ValueError:
        notes.append(f"budgets.txt line {n} ignored: {line}")

# ---- LoreCore tests: swift test log ---------------------------------------------------------
# Apple:  Test Case '-[LoreCoreTests.PerformanceTests testX]' measured [Time, seconds] average: ...
#         ... measured [Clock Monotonic Time, s] average: 0.001, ..., values: [0.0012, ...]
# Linux:  Test Case 'PerformanceTests.testX' measured [Time, seconds] average: ...
MEASURED = re.compile(r"Test Case '-?\[?(?:\w+\.)?(\w+)[ .](\w+)\]?' measured "
                      r"\[([^\]]+?), (\w+)\] average: ([-0-9.eE+]+)(.*)")
VALUES = re.compile(r"values: \[([^\]]*)\]")

logic = {}
log_text = read_text(log_path, "test log")
if log_text is not None:
    for m in MEASURED.finditer(log_text):
        _, test, label, unit, average, rest = m.groups()
        if "Time" not in label or unit not in TO_MS:
            continue
        values = VALUES.search(rest)
        nums = [float(v) for v in values.group(1).split(",") if v.strip()] if values else []
        # The printed average has 3 decimals (0.000 for sub-ms work); the values list doesn't.
        logic[metric_name(test)] = ((sum(nums) / len(nums)) if nums else float(average)) * TO_MS[unit]
    if not logic:
        notes.append("test log: no 'measured [...Time...]' lines found")
    if not config:
        if "Building for production" in log_text:
            config = "release (from log)"
        elif "Building for debugging" in log_text:
            config = "debug (from log)"
        else:
            config = "unknown (from log)"

# ---- LoreCore / app tests: xcresult bundle --------------------------------------------------
if xcresult and not os.path.exists(xcresult):
    notes.append(f"xcresult: {source_name(xcresult)} not found; skipped")
elif xcresult:
    code, out, err = run(["xcrun", "xcresulttool", "get", "test-results", "metrics",
                          "--path", xcresult, "--compact"], timeout=120)
    found = 0
    try:
        if code != 0:
            raise ValueError(next((l.strip() for l in err.splitlines() if l.strip()), "no output"))
        data = json.loads(out)
        tests = data if isinstance(data, list) else data.get("tests", [])
        for t in tests:
            test = str(t.get("testIdentifier", "")).split("/")[-1]
            for test_run in t.get("testRuns") or []:
                for metric in test_run.get("metrics") or []:
                    unit = str(metric.get("unitOfMeasurement", ""))
                    nums = [x for x in metric.get("measurements") or [] if isinstance(x, (int, float))]
                    if "Time" in str(metric.get("displayName", "")) and unit in TO_MS and nums:
                        logic[metric_name(test)] = sum(nums) / len(nums) * TO_MS[unit]
                        found += 1
        if not found:
            notes.append("xcresult: no timing metrics in the bundle")
    except (ValueError, AttributeError, TypeError) as e:
        notes.append(f"xcresult: format not supported here ({e}); skipped")

# ---- app signposts --------------------------------------------------------------------------
SIGNPOST = re.compile(r"\bperf ([A-Za-z0-9_.\-]+) ([0-9]+(?:\.[0-9]+)?) ms\b")
signposts = {}
text = read_text(signposts_path, "signposts")
if text is not None:
    samples = {}
    for m in SIGNPOST.finditer(text):
        samples.setdefault(m.group(1), []).append(float(m.group(2)))
    signposts = {k: (statistics.median(v), len(v)) for k, v in samples.items()}
    if not signposts:
        notes.append("signposts: no 'perf <name> <ms> ms' lines found")

# ---- database: psql output of hot_queries.sql -----------------------------------------------
db = {}
text = read_text(sql_path, "sql")
if text is not None:
    label = None
    for line in text.splitlines():
        m = re.search(r"== perf-query: (\S+)", line)
        if m:
            label = m.group(1)
            continue
        m = re.search(r"Execution Time: ([0-9.]+) ms", line)
        if m and label and label not in db:
            db[label] = float(m.group(1))
    if not db:
        notes.append("sql: no '== perf-query' / 'Execution Time' pairs found")

measured = {
    "logic": {k: (v, 1) for k, v in logic.items()},
    "signpost": signposts,
    "db": {k: (v, 1) for k, v in db.items()},
}


# ---- rows -----------------------------------------------------------------------------------
def fmt(ms):
    if ms is None:
        return "--"
    if ms >= 100:
        return f"{ms:,.0f} ms"
    if ms >= 10:
        return f"{ms:.1f} ms"
    if ms >= 1:
        return f"{ms:.2f} ms"
    return f"{ms:.3f} ms"


def row(name, sample, budget):
    value, count = sample if sample else (None, 0)
    status = "N/A" if value is None or budget is None else ("FAIL" if value > budget else "PASS")
    return {"metric": f"{name} (n={count})" if count > 1 else name,
            "value": fmt(value), "budget": fmt(budget), "status": status}


sections = []
for key, title, subtitle in SECTIONS:
    rows, listed = [], set()
    for name, budget in budgets[key]:
        listed.add(name)
        rows.append(row(name, measured[key].get(name), budget))
    for name in sorted(set(measured[key]) - listed):
        rows.append(row(name, measured[key][name], None))
    sections.append((title, subtitle, rows))

all_rows = [r for _, _, rows in sections for r in rows]
counts = {s: sum(r["status"] == s for r in all_rows) for s in ("PASS", "FAIL", "N/A")}

# ---- info block -----------------------------------------------------------------------------
_, commit, _ = run(["git", "rev-parse", "--short", "HEAD"])
_, branch, _ = run(["git", "rev-parse", "--abbrev-ref", "HEAD"])
_, dirty, _ = run(["git", "status", "--porcelain", "--untracked-files=no", "--", ".", ":(exclude)docs/perf"])
git_line = (commit or "--") + (f" on {branch}" if branch else "") + (" (+ uncommitted changes)" if dirty else "")
_, chip, _ = run(["sysctl", "-n", "machdep.cpu.brand_string"])
mac = platform.mac_ver()[0]
machine = " / ".join(p for p in [chip or platform.processor(),
                                 f"macOS {mac}" if mac else platform.platform(),
                                 platform.machine()] if p)


tests_from = source_name(log_path) if test_source == "log" else test_source
info = [
    ("Date/Time", datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")),
    ("Git commit", git_line),
    ("Config", config or "--"),
    ("Machine", machine or "--"),
    ("Sources", f"tests: {tests_from}{' + ' + source_name(xcresult) if xcresult else ''}"
                f" | signposts: {source_name(signposts_path)} | sql: {source_name(sql_path)}"),
]

# ---- layout: each line is a list of (text, css class) segments --------------------------------
w = [max([30] + [len(r["metric"]) for r in all_rows]), 12, 12, 6]
width = 1 + sum(x + 3 for x in w)


def border(left, mid, right):
    return [(left + mid.join("─" * (x + 2) for x in w) + right, "frame")]


def cells(values, classes):
    segs = [("│", "frame")]
    for (text, align), x, cls in zip(values, w, classes):
        segs += [(" ", None), (text.ljust(x) if align == "l" else text.rjust(x), cls), (" ", None), ("│", "frame")]
    return segs


STATUS_CLASS = {"PASS": "pass", "FAIL": "fail", "N/A": "na"}
lines = [
    [("╔" + "═" * (width - 2) + "╗", "frame")],
    [("║", "frame"), ("LORE PERFORMANCE SETUP UTILITY".center(width - 2), "title"), ("║", "frame")],
    [("╚" + "═" * (width - 2) + "╝", "frame")],
    [],
]
for label, value in info:
    lines.append([("  " + (label + " ").ljust(18, "."), None), (" " + value, "v")])
for title, subtitle, rows in sections:
    # "═╡ " + title + " ╞" + fill = width, the same as the banner and the tables.
    lines += [[], [("═╡ ", "frame"), (title, "h"), (" ╞" + "═" * (width - len(title) - 5), "frame")],
              [("  " + subtitle, None)]]
    lines.append(border("┌", "┬", "┐"))
    lines.append(cells([("Metric", "l"), ("Value", "r"), ("Budget", "r"), ("Status", "l")], ["head"] * 4))
    lines.append(border("├", "┼", "┤"))
    for r in rows or [{"metric": "(no metrics)", "value": "--", "budget": "--", "status": "N/A"}]:
        over = r["status"] == "FAIL"
        lines.append(cells([(r["metric"], "l"), (r["value"], "r"), (r["budget"], "r"), (r["status"], "l")],
                           [None, "over" if over else "v", None, STATUS_CLASS[r["status"]]]))
    lines.append(border("└", "┴", "┘"))
lines += [[], [("  Summary: ", None), (f"{counts['PASS']} PASS", "pass"), ("   ", None),
               (f"{counts['FAIL']} FAIL", "fail" if counts["FAIL"] else "v"), ("   ", None),
               (f"{counts['N/A']} N/A", "na")]]
for note in notes:
    lines.append([("  Note: " + note, None)])

text_out = "\n".join("".join(t for t, _ in line).rstrip() for line in lines) + "\n"
footer = "Esc: Exit    ↑↓: Select Item    F5: Rerun scripts/perf-report.sh"


def span(text, cls):
    text = html.escape(text)
    return f'<span class="{cls}">{text}</span>' if cls else text


body = "\n".join("".join(span(t, c) for t, c in line) for line in lines)
body += "\n\n" + span((" " + footer).ljust(width), "foot")
page = f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Lore Performance Setup Utility</title>
<style>
body {{ background: #0000AA; color: #AAAAAA; margin: 0; padding: 24px;
       font-family: ui-monospace, Menlo, Consolas, "Courier New", monospace; font-size: 15px; line-height: 1.25; }}
pre {{ margin: 0 auto; width: max-content; font: inherit; }}
.frame, .na {{ color: #AAAAAA; }}
.v, .pass {{ color: #FFFFFF; }}
.title, .h, .head, .over, .fail {{ color: #FFFF55; }}
.title, .h, .fail {{ font-weight: bold; }}
.foot {{ background: #AAAAAA; color: #0000AA; }}
</style>
</head>
<body>
<pre>
{body}
</pre>
</body>
</html>
"""

os.makedirs(out_dir, exist_ok=True)
with open(os.path.join(out_dir, "latest.txt"), "w", encoding="utf-8") as f:
    f.write(text_out)
with open(os.path.join(out_dir, "dashboard.html"), "w", encoding="utf-8") as f:
    f.write(page)
print(text_out, end="")
print("\nWrote docs/perf/dashboard.html and docs/perf/latest.txt")
