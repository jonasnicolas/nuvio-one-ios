---
name: portfolio-handoff
description: Regenerate the cross-project handoff Markdown (PROJECT_MEMORY_FOR_GROK.md) that briefs ANOTHER AI assistant — Grok, ChatGPT, a fresh Claude — on everything built across Jonas's repos (train-crews, Drivelog/DriveLogix, homelogix, openlane-rentals, nuvio-one-ios). Use when asked to export memories, make a context/handoff/onboarding doc for another bot, "regenerate the Grok file", summarize everything we've done since inception, or refresh the portfolio summary. Collects facts from every checkout with a script, then writes the narrative from the repos' own docs, redacted for an outside reader.
---

# Portfolio handoff

The output is ONE Markdown file another assistant can read cold. It is a
summary of documents that already exist in the repos — `CLAUDE.md`,
`AGENTS.md`, `HIERARCHY.md`, `docs/*`, handover files — so **the repos are
the source of truth and the file says so at the top.** Nothing here is a
private memory; there is none. Do not invent history the docs don't hold.

## Steps

1. **Make sure every repo is checked out and current.** The collector reads
   whatever git checkouts sit under one root (default: the parent of the repo
   holding this skill — `/home/user` in a cloud session). A missing repo is
   simply absent from the result, so list the root first and attach any repo
   in scope with `add_repo` + clone. `git fetch origin main` in each; read
   `origin/main`'s docs, not a stale feature branch's.

2. **Run the collector:**

   ```sh
   node .claude/skills/portfolio-handoff/collect.mjs --self-test
   node .claude/skills/portfolio-handoff/collect.mjs --out <scratchpad>/digest.md
   # options: --root <dir>   --only train-crews,homelogix
   ```

   It prints, per repo: remote, history span, detected stack, the last 12
   merged PR titles, the "read before you touch" index out of
   `CLAUDE.md`/`AGENTS.md`, load-bearing rule headlines, open-item headings
   and the docs inventory — all passed through `redact()`.

3. **Write the handoff** from `template.md`, using the digest for facts and
   the repos' own instruction files for meaning. Keep the template's section
   order. Per repo: what it is, stack, how it deploys, the 5–10 rules a
   newcomer would otherwise get wrong, what shipped recently, what is open,
   and where to read first. Prefer the doc's own phrasing for rules; cite the
   doc by path so the reader can go deeper. Recent merges are what changed
   since the last handoff — lead each repo's "recent" line with them.

4. **Redact before you save — the file leaves Anthropic.** The script
   redacts what it emits; anything you add by hand must clear the same bar:
   no API keys, tokens, signing/team/issuer IDs, server IPs or hostnames of
   private boxes, passwords, personal email addresses or phone numbers, crew
   members' real names beyond what is needed to explain a rule. Re-run
   `grep -nE '@|[0-9]{1,3}(\.[0-9]{1,3}){3}|secret|token|issuer|team id'`
   over the final file and justify every hit.

5. **Save and deliver.** Write to the scratchpad as
   `PROJECT_MEMORY_FOR_GROK.md` (not into a repo — it is a derived export,
   and committing it creates a second copy that goes stale). Send it with
   `SendUserFile`. In the reply, list what changed since the previous version
   if one is in the conversation.

## Rules

- **Keep the "How Jonas works" preamble from `template.md`** and update it
  only when a repo doc or Jonas says something new about working style.
- **A summary, not a mirror.** Aim for roughly 300–500 lines total. The
  reader is told where the full docs live; dumping `CLAUDE.md` (thousands of
  lines) defeats the point.
- **Don't carry stale claims.** Several repo docs say parts of themselves are
  stale (e.g. openlane-rentals' handoff header). Trust code and the newest
  doc section over the oldest.
- **Never put this file in a commit or a PR.** It is the export, not a source.

## Maintaining the collector

`collect.mjs --self-test` holds the redaction rules to a table of strings
that must be scrubbed AND a table that must survive (branch slugs, doc
section signs, crew seat notation). The second table is there because the
first version's long-token rule ate every branch name in the merge list —
an over-broad redactor makes the digest useless as quietly as an under-broad
one makes it unsafe. Add a case to BOTH tables with any rule change.
