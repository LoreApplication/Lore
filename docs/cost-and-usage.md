# Lore: cost, token use and efficiency

Snapshot taken Thursday, Dec 10, 2026, about 4:51 PM ET. It covers Lore work from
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

### Tokens by model

| Model | Input | Output | Cache write (5 min) | Cache write (1 h) | Cache read | Total tokens | Sessions |
|---|---:|---:|---:|---:|---:|---:|---:|
| Opus 5.5 | 6,506 | 4,059,466 | 1,810,058 | 10,585,415 | 418,416,714 | 434,878,159 | 74 |
| Fable 5.2 | 1,266 | 2,157,025 | 524,623 | 5,948,131 | 85,374,150 | 94,005,195 | 28 |
| Sonnet 5.5 | 6 | 10,038 | 0 | 23,346 | 69,821 | 103,211 | 1 |
| Haiku 5.5 | 16 | 3,920 | 23,695 | 0 | 16,030 | 43,661 | 4 |
| **All** | 7,794 | 6,230,449 | 2,358,376 | 16,556,892 | 503,876,715 | **529,030,226** | 102 |

Session counts are per model, so a session that used two models is counted under each.
There are 102 distinct sessions overall.

About 95% of all tokens are cache reads (503.9M of 529.0M). These are repeated context
re-read on each step of a long agent run, and they are the cheapest token type.

### Cost

- **Actual extra cost: $0** beyond Ben's Claude subscription. Claude Code here runs on
  the subscription, not the pay-per-use API.
- **API-equivalent estimate: about $463.** This is what the same tokens would have cost
  at Anthropic's published pay-per-use API prices. It is not money spent.

| Model | API-equivalent estimate |
|---|---:|
| Opus 5.5 | $258.63 |
| Fable 5.2 | $203.78 |
| Sonnet 5.5 | $0.20 |
| Haiku 5.5 | $0.01 |
| **All** | **$462.62** |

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
6,506 × $4 + 4,059,466 × $20 + 1,810,058 × $5 + 10,585,415 × $8 + 418,416,714 × $0.20,
all ÷ 1,000,000 = **$258.63**.

### By day (ET)

| Day | Model | Total tokens | API-equivalent estimate |
|---|---|---:|---:|
| Dec 7 (from 10:15 PM) | Opus 5.5 + Haiku 5.5 | 71.3M | $69.11 |
| Dec 8 | Fable 5.2 | 94.0M | $203.78 |
| Dec 8 | Opus 5.5 + Haiku 5.5 | 31.4M | $14.30 |
| Dec 9 | Opus 5.5 + Sonnet 5.5 + Haiku 5.5 | 272.3M | $143.45 |
| Dec 10 (to 4:51 PM) | Opus 5.5 + Haiku 5.5 | 59.9M | $31.87 |

Fable 5.2 costs about twice as much per token as Opus 5.5, so Dec 8's Fable work is a
large share of the dollar estimate despite fewer tokens.

### Cross-check: Lore Tasks Slack List

The "Tokens used" column on the Lore Tasks list has a number on 26 rows, which add up to
about **277.9M** tokens. Most other rows say "not logged", "pending" or "n/a". So the list
covers only about half of the 529.0M in the transcripts. Use the transcripts for totals
and the list for per-job detail.

---

## 2. Ben's Grok usage (Grok Bot / Code Bot / Cursor)

**Source:** the subscription usage report for Ben's Grok "Super" plan, read Dec 10, 2026
(this session's reading: 98% of the weekly limit used). The report gives **percentages
only**. There are no Grok token counts anywhere we can see.

| Measure | Share |
|---|---:|
| Weekly limit used, all apps on the plan | 98% |
| Of that used amount, Grok Bot | 58.8% → about 57.6% of the weekly limit |
| Code Bot's share of Grok Bot usage | 68% |
| **Code Bot's share of the weekly limit** | **about 39%** (0.98 × 0.588 × 0.68) |

An earlier reading at 4 PM ET gave 96.7% used with Grok Bot at 57.5% of the limit, so
Grok Bot's share is stable at about 57–58%.

The report's window is "this week" (Dec 5 – Dec 10, UTC), which starts before Lore did.
Code Bot also does some non-Lore work, so Code Bot's share is an upper bound for Lore.

### Cost

- **Plan:** Super, **$100 per month** (grok.com/plans, checked by third-party trackers
  Dec 10, 2026). It includes one weekly usage pool shared across Grok, Grok Bot and
  Cursor, and Super is listed as 15× the Plus pool.
- **No token or dollar allowance is published** for the weekly pool. xAI describes usage
  only as ratios between plans.
- **Weekly plan cost:** $100 × 12 ÷ 52 = **$23.08 per week**.

| Slice | Share of weekly limit | Plan-cost share (estimate) |
|---|---:|---:|
| All used this week | 98% | $22.62 |
| Grok Bot | about 57.6% | $13.30 |
| **Code Bot** | **about 39.2%** | **$9.04** |

**Estimate:** Code Bot's Grok usage this week is worth about **$9 of the Super plan**.
This is a share of a fixed subscription, not extra spend.

**Token estimate: not possible from published data.** For rough scale only, Grok 4.7's
API price is $2 per million input tokens, $6 per million output and $0.50 per million
cached input (below 200K prompt tokens). At those prices $9 would buy somewhere between
about 1.5M tokens (all output) and 18M tokens (all cached input). Treat that as a wide
range, not a measurement.

**Cursor cloud agents** were used on Lore on Dec 7–8. The usage report does not break
them out (it says it can't see Cursor usage on its own), so their tokens and cost are
**unknown / not itemized**.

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
- **Ben's Grok:** Code Bot is 68% of Grok Bot's usage this week. Within Code Bot, chats
  with the user are 45% and routines 20%. Heavy reading and reviewing inside chat, and
  Cursor cloud agents on Dec 7–8, were the main drivers on the Grok side.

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
   Record the Code Bot share. Don't create a dedicated routine for it.

---

## Combined line

Ben's Claude: 529.0M tokens, $0 extra beyond the subscription (API-equivalent estimate
about $463). Ben's Grok: no token counts published; Code Bot is about 39% of this week's
weekly limit, about $9 of the $100/month Super plan (estimate). Noah's side: pending.

The log-screen job (#153) was still running at snapshot time, so the Claude totals keep
growing slowly. Re-run the script for current numbers.
