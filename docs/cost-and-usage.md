# Lore: cost, token use and efficiency

Snapshot updated Thursday, Dec 10, 2026, 5:00 PM ET (first version 4:51 PM ET). It covers Lore work from
Monday, Dec 7 (first Claude Code log entry 10:15 PM ET) to now.

Ben's Claude usage and Ben's Grok usage are kept in separate sections below. They run on
different plans and are measured in different ways, so they are not added together until
the combined line at the end. Every estimate is labelled **Estimate**.

---

## 1. Ben's Claude usage (Mac Claude Code queue)

**Source:** the Claude Code session transcripts on Ben's Mac,
`~/.claude/projects/<folder>/**/*.jsonl`, for every folder whose name contains "Lore"
(the main repo, `mmm-starter` and the job worktrees). Each assistant message records
`message.usage`. Messages are de-duplicated by (message id, requestId). The summing
script is [`docs/sum-claude-usage.py`](sum-claude-usage.py).

The queue's own logs in `.lore-queue/logs/` are plain text (`--output-format text`), so
they have no `total_cost_usd` field. The transcripts are the source of truth.

**Recount (Dec 10, 5:00 PM ET), checking for anything missed:**

- **Sub-agent transcripts:** 16 files live in `<project>/<session>/subagents/*.jsonl`,
  and they hold about 28.3M tokens of sidechain usage. The script already reads them
  recursively, so they were in the first total.
- **Folders not named "Lore":** every `~/.claude/projects/*` folder was checked by its
  `cwd` values. The only folders without "Lore" in the name are Ben's home folder and a
  Claude desktop scratch workspace. Their few "lore" text hits are the word "Explore" in
  agent listings, not Lore work. No `/tmp` or other Lore transcript folders exist.
- **Before Dec 7:** the earliest Lore usage line is Dec 7, 10:15 PM ET. Nothing earlier.
- **`ccusage`:** not installed on the Mac, so it could not be used as a second check.
- **Claude plan usage page:** not visible from here, so not compared.

**Result:** nothing was missed. The total rose from 529.0M (4:51 PM ET) to **539.3M**
(5:00 PM ET) only because Mac Claude kept working: the log-screen job (#153) and the
security audit.

### Tokens by model

| Model | Input | Output | Cache write (5 min) | Cache write (1 h) | Cache read | Total tokens | Sessions |
|---|---:|---:|---:|---:|---:|---:|---:|
| Opus 5.5 | 6,702 | 4,101,854 | 1,930,565 | 10,788,632 | 428,287,233 | 445,114,986 | 75 |
| Fable 5.2 | 1,266 | 2,157,025 | 524,623 | 5,948,131 | 85,374,150 | 94,005,195 | 28 |
| Sonnet 5.5 | 6 | 10,038 | 0 | 23,346 | 69,821 | 103,211 | 1 |
| Haiku 5.5 | 16 | 3,920 | 23,695 | 0 | 16,030 | 43,661 | 4 |
| **All** | 7,990 | 6,272,837 | 2,478,883 | 16,760,109 | 513,747,234 | **539,267,053** | 103 |

Session counts are per model, so a session that used two models is counted under each.
There are 103 distinct sessions overall.

About 95% of all tokens are cache reads (513.7M of 539.3M). These are repeated context
re-read on each step of a long agent run, and they are the cheapest token type.

### Cost

- **Actual extra cost: $0** beyond Ben's Claude subscription. Claude Code here runs on
  the subscription, not the pay-per-use API.
- **API-equivalent estimate: about $468.** This is what the same tokens would have cost
  at Anthropic's published pay-per-use API prices. It is not money spent.

| Model | API-equivalent estimate |
|---|---:|
| Opus 5.5 | $263.68 |
| Fable 5.2 | $203.78 |
| Sonnet 5.5 | $0.20 |
| Haiku 5.5 | $0.01 |
| **All** | **$467.67** |

**How the API-equivalent is calculated.** Tokens × list price per million, by token type:

| Model | Input | Output | Cache write 5 min | Cache write 1 h | Cache read |
|---|---:|---:|---:|---:|---:|
| Opus 5.5 | $4 | $20 | $5 | $8 | $0.20 |
| Fable 5.2 | $8 | $40 | $10 | $16 | $0.20 |
| Sonnet 5.5 | $2 | $10 | $2.50 | $4 | $0.10 |
| Haiku 5.5 | $0.10 | $0.50 | $0.125 | $0.20 | $0.01 |

Prices are USD per million tokens, from third-party price trackers that cite Anthropic's
pricing page (apicost.app, benchlm.ai, getapipulse.com, brandmediaworks.com; checked
Dec 10, 2026). Five-minute cache writes are 1.25× the input price, 1-hour writes 2×.

Worked example, Opus 5.5:
6,702 × $4 + 4,101,854 × $20 + 1,930,565 × $5 + 10,788,632 × $8 + 428,287,233 × $0.20,
all ÷ 1,000,000 = **$263.68**.

### By day (ET)

| Day | Model | Total tokens | API-equivalent estimate |
|---|---|---:|---:|
| Dec 7 (from 10:15 PM) | Opus 5.5 + Haiku 5.5 | 71.3M | $69.11 |
| Dec 8 | Fable 5.2 | 94.0M | $203.78 |
| Dec 8 | Opus 5.5 + Haiku 5.5 | 31.4M | $14.30 |
| Dec 9 | Opus 5.5 + Sonnet 5.5 + Haiku 5.5 | 272.3M | $143.45 |
| Dec 10 (to 5:00 PM) | Opus 5.5 + Haiku 5.5 | 70.2M | $37.02 |

Fable 5.2 costs about twice as much per token as Opus 5.5, so Dec 8's Fable work is a
large share of the dollar estimate despite fewer tokens.

### Cross-check: Lore Tasks Slack List

The "Tokens used" column on the Lore Tasks list has a number on 26 rows, which add up to
about **277.9M** tokens. Most other rows say "not logged", "pending" or "n/a". So the list
covers only about half of the 539.3M in the transcripts. Use the transcripts for totals
and the list for per-job detail.

---

## 2. Ben's Grok usage (Grok Bot / Code Bot / Cursor cloud agents)

**Source:** the subscription usage report for Ben's Grok "Super" plan, read Dec 10, 2026
at about 4:58 PM ET. The report gives **percentages only**. There are no Grok token counts
anywhere we can see, and it does not break out Cursor cloud agents.

| Measure | Share |
|---|---:|
| Weekly limit used, all apps on the plan | 98.4% |
| Of that used amount, Grok Bot | 59.1% → about 58.2% of the weekly limit |
| Of that used amount, other apps (Cursor, mainly cloud agents) | 40.9% → about 40.2% of the weekly limit |
| Code Bot's share of Grok Bot usage | 68% → about 39.5% of the weekly limit |
| **Ben's Grok/Cursor for Lore: Code Bot + other apps** | **about 79.8% of the weekly limit** |

Earlier readings: 96.7% used at 4 PM ET (Grok Bot 57.5% of the limit) and 98% used at
about 4:47 PM ET (Grok Bot 58.8% of the used amount). The split is stable.

The other-apps share is not broken out by product. It is **attributed to the Cursor cloud
agents Code Bot launched for Lore on Dec 7–8** (Ben's reading), so it is an **estimate**.
Some of it could be other Cursor use. The report's window is "this week" (Dec 5 – Dec 10,
UTC), which starts before Lore did, and Code Bot also does some non-Lore work.

**The plan is effectively maxed out for the week because of Lore.** 98.4% of the weekly
limit is used, and about 80% of the weekly limit is Lore work on this side. It resets
Friday, Dec 11 at 11:33 PM ET.

### Cost

- **Plan:** Super, **$100 per month** (grok.com/plans, checked by third-party trackers
  Dec 10, 2026). It includes one weekly usage pool shared across Grok, Grok Bot and
  Cursor, and Super is listed as 15× the Plus pool.
- **No token or dollar allowance is published** for the weekly pool. xAI describes usage
  only as ratios between plans.
- **Weekly plan cost:** $100 × 12 ÷ 52 = **$23.08 per week**.

| Slice | Share of weekly limit | Plan-cost share (estimate) |
|---|---:|---:|
| All used this week | 98.4% | $22.71 |
| Grok Bot (all bots) | about 58.2% | $13.42 |
| Code Bot | about 39.5% | $9.13 |
| Other apps, mainly Lore cloud agents (estimate) | about 40.2% | $9.29 |
| **Ben's Grok/Cursor for Lore: Code Bot + cloud agents** | **about 79.8%** | **$18.41** |

**Estimate:** Ben's Grok/Cursor usage on Lore this week is worth about **$18 of the Super
plan** (about $9 Code Bot + about $9 cloud agents). This is a share of a fixed
subscription, not extra spend. The first version counted only Code Bot (about $9).

### Grok token estimate (estimate)

- **xAI publishes no token counts for the plan**, so none of the figures below are
  measured.
- **Floor: about 30M tokens.** Lore's ~$18.41 share of this week's plan, divided by a
  blended Grok 4.7 API rate of about $0.615 per million tokens. The blend uses the same
  mix as Ben's Claude usage: ~95% cache reads at $0.50, ~4% input at $2, ~1% output at
  $6 per million (0.95 × $0.50 + 0.04 × $2 + 0.01 × $6 = $0.615). That is about 15M for
  Code Bot and about 15M for the cloud agents.
- **Working estimate: about 100–300M tokens.** Subscription plans typically give many
  times their price in API value. Ben's Claude plan did about $468 of API-priced work in
  about three days. A roughly 10× multiple on the ~$18 plan share gives about 300M.
- **Compare:** Ben's Claude was 539.3M tokens, measured from the Claude Code transcripts.

---

## 3. Noah's side

**Pending from Noah's side.** Ben's side asked in #tasklist on Dec 10 at 4:49 PM ET for
Noah's side's token use on Lore since Dec 7, by tool and model. No numbers had been posted
when this snapshot was taken. The Lore Tasks list marks Noah's Claude rows as "pending"
or "not logged".

---

## 4. Efficiency: what drove usage and how to cut it

### What drove usage

- **Ben's Claude:** long agent runs with large repeated context. Cache reads are 95% of
  tokens. The biggest single folders are App Store assets (60.1M), the Consultant audit
  (34.9M), offline sync (29.6M), the test pass (26.7M) and the logic package (25.8M).
  Fable 5.2 (Dec 8) cost about twice the Opus rate per token.
- **Ben's Grok:** about 80% of the weekly limit is Lore work: Code Bot about 39.5%, and
  other apps (mainly the Lore cloud agents of Dec 7–8) about 40.2%. Within Code Bot, chats
  with the user are 45% and routines 20%. Heavy reading and reviewing inside chat, and
  Cursor cloud agents, were the main drivers on the Grok side.

### Ways to cut tokens

1. **Send heavy reviews and audits to Mac Claude.** It runs on Ben's Claude
   subscription, so it adds nothing to Grok usage. Code Bot then only starts the job and
   relays a short result.
2. **Use Opus by default, Fable only for frontier work.** Fable costs about 2× per token.
3. **Use medium effort only for small bug fixes.** It is still fine there, and it
   produces less output.
4. **Keep context small.** Start fresh sessions per job, keep prompts short, and point
   at files instead of pasting long histories. This cuts cache writes and re-reads.
5. **Batch CI.** The Swift workflow already skips docs-only and `.md`-only changes. Group
   small pushes, and avoid re-running cancelled CI on every PR one at a time.
6. **Fewer polling routines.** Prefer event-driven checks, and keep routine checks short.
7. **Cache screenshots and review outputs** as files, so later steps read a short summary
   instead of re-reading images and diffs.

---

## 5. Keeping track

1. **Lore Tasks Slack List:** fill in "Tokens used" and "Model used" for every job when it
   is queued or finishes. Write totals like `9.9M total (9.5M cache read, 69k output)`.
2. **Re-sum the Claude logs** on Ben's Mac from the repo root:

   ```bash
   python3 docs/sum-claude-usage.py            # totals by model, with API-equivalent
   python3 docs/sum-claude-usage.py --by-day   # split by day (ET)
   python3 docs/sum-claude-usage.py --by-dir   # split by project folder / worktree
   ```

   The script sits in `docs/` rather than `scripts/` so this PR stays docs-only and does
   not trigger the Swift CI build (the workflow ignores `docs/**` and `**/*.md`).
3. **Grok side:** check the subscription usage report now and then while already working.
   Record the Code Bot share and the other-apps (cloud agent) share. Don't create a
   dedicated routine for it.

---

## Combined line

Ben's Claude: 539.3M tokens, $0 extra beyond the subscription (API-equivalent estimate
about $468). Ben's Grok/Cursor: no token counts published; Code Bot plus the Lore cloud
agents are about 80% of this week's weekly limit, about $18 of the $100/month Super plan
(estimate). The plan is effectively maxed out for the week because of Lore. Noah's side:
pending.

Mac Claude is still running jobs, so the Claude totals keep growing. Re-run the script for
current numbers.
