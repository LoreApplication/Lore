#!/usr/bin/env python3
"""Re-sum Claude Code token use for Lore from the local session transcripts.

Reads ~/.claude/projects/<dir>/**/*.jsonl for every project folder whose name
contains "lore" (the main repo, mmm-starter and the job worktrees). Each
assistant line carries message.usage; lines are de-duplicated by
(message id, requestId) so resumed or forked sessions are not double counted.

Usage:
  python3 docs/sum-claude-usage.py            # totals by model
  python3 docs/sum-claude-usage.py --by-day   # also split by day (ET)
  python3 docs/sum-claude-usage.py --by-dir   # also split by project folder

Prints token counts and an API-equivalent estimate. No secrets are read.
"""
import argparse, collections, datetime, glob, json, os

# Anthropic API list prices, USD per million tokens (checked Dec 10, 2026).
# input, output, 5-minute cache write, 1-hour cache write, cache read.
PRICES = {
    "claude-opus-5-5":   dict(i=4.0, o=20.0, w5=5.0,  w1=8.0,  r=0.20),
    "claude-fable-5-2":  dict(i=8.0, o=40.0, w5=10.0, w1=16.0, r=0.20),
    "claude-sonnet-5-5": dict(i=2.0, o=10.0, w5=2.5,  w1=4.0,  r=0.10),
    "claude-haiku-5-5":  dict(i=0.1, o=0.5,  w5=0.125, w1=0.2, r=0.01),
}
ET = datetime.timezone(datetime.timedelta(hours=-5))
KEYS = ("in", "out", "cw5", "cw1", "cr")


def cost(model, c):
    p = PRICES.get(model)
    if not p:
        return None
    return (c["in"] * p["i"] + c["out"] * p["o"] + c["cw5"] * p["w5"]
            + c["cw1"] * p["w1"] + c["cr"] * p["r"]) / 1e6


def fmt(model, c, sessions, grand_usd=0.0):
    total = sum(c[k] for k in KEYS)
    usd = grand_usd if model == "ALL" else cost(model, c)
    usd_s = "n/a" if usd is None else f"${usd:,.2f}"
    return (f"{model:20s} input {c['in']:>10,}  output {c['out']:>10,}  "
            f"cache write 5m {c['cw5']:>10,}  1h {c['cw1']:>10,}  "
            f"cache read {c['cr']:>13,}  total {total:>13,}  "
            f"sessions {sessions:>3}  API-equiv {usd_s}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=os.path.expanduser("~/.claude/projects"))
    ap.add_argument("--match", default="lore")
    ap.add_argument("--by-day", action="store_true")
    ap.add_argument("--by-dir", action="store_true")
    a = ap.parse_args()

    seen = set()
    by_model = collections.defaultdict(collections.Counter)
    sess_model = collections.defaultdict(set)
    by_day = collections.defaultdict(lambda: collections.defaultdict(collections.Counter))
    by_dir = collections.defaultdict(collections.Counter)
    stamps = []

    for d in sorted(glob.glob(os.path.join(a.root, "*"))):
        if a.match.lower() not in os.path.basename(d).lower():
            continue
        for f in glob.glob(os.path.join(d, "**", "*.jsonl"), recursive=True):
            with open(f, errors="ignore") as fh:
                for line in fh:
                    if '"usage"' not in line:
                        continue
                    try:
                        o = json.loads(line)
                    except ValueError:
                        continue
                    if o.get("type") != "assistant":
                        continue
                    m = o.get("message") or {}
                    u = m.get("usage")
                    if not u:
                        continue
                    key = (m.get("id"), o.get("requestId"))
                    if key in seen:
                        continue
                    seen.add(key)
                    cc = u.get("cache_creation") or {}
                    e5 = cc.get("ephemeral_5m_input_tokens", 0) or 0
                    e1 = cc.get("ephemeral_1h_input_tokens", 0) or 0
                    cw = u.get("cache_creation_input_tokens", 0) or 0
                    if e5 + e1 == 0:
                        e5 = cw  # older lines lack the split; treat as 5-minute
                    vals = dict(in_=u.get("input_tokens", 0) or 0,
                                out=u.get("output_tokens", 0) or 0,
                                cw5=e5, cw1=e1,
                                cr=u.get("cache_read_input_tokens", 0) or 0)
                    vals["in"] = vals.pop("in_")
                    model = m.get("model", "?")
                    if sum(vals.values()) == 0:
                        continue
                    sid = o.get("sessionId") or f
                    day = "?"
                    ts = o.get("timestamp")
                    if ts:
                        t = datetime.datetime.fromisoformat(ts.replace("Z", "+00:00"))
                        stamps.append(t)
                        day = t.astimezone(ET).strftime("%Y-%m-%d")
                    by_model[model].update(vals)
                    sess_model[model].add(sid)
                    by_day[day][model].update(vals)
                    by_dir[os.path.basename(d)].update(vals)

    grand = collections.Counter()
    grand_usd = 0.0
    print("== By model ==")
    for model in sorted(by_model, key=lambda k: -sum(by_model[k].values())):
        print(fmt(model, by_model[model], len(sess_model[model])))
        grand.update(by_model[model])
        grand_usd += cost(model, by_model[model]) or 0.0
    all_sessions = len(set().union(*sess_model.values())) if sess_model else 0
    print(fmt("ALL", grand, all_sessions, grand_usd))
    print(f"API-equivalent estimate (not money spent): ${grand_usd:,.2f}")
    if stamps:
        print("Range (ET):", min(stamps).astimezone(ET).strftime("%Y-%m-%d %H:%M"),
              "to", max(stamps).astimezone(ET).strftime("%Y-%m-%d %H:%M"))

    if a.by_day:
        print("\n== By day (ET) ==")
        for day in sorted(by_day):
            for model, c in by_day[day].items():
                print(day, fmt(model, c, 0))
    if a.by_dir:
        print("\n== By project folder ==")
        for d in sorted(by_dir, key=lambda k: -sum(by_dir[k].values())):
            c = by_dir[d]
            print(f"{sum(c[k] for k in KEYS):>13,}  {d}")


if __name__ == "__main__":
    main()
