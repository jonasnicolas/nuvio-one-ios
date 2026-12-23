# Project memory handoff — Jonas's portfolio (written by Claude, {{DATE}})

> Purpose: give another AI assistant (Grok) the working context Claude has built
> up across sessions. Claude does not keep private memory between sessions —
> everything below comes from the durable notes checked into each repository
> (`CLAUDE.md`, `AGENTS.md`, `docs/*`, handover files) and git history.
> **Those files are the source of truth.** If this summary and a repo doc
> disagree, the repo doc wins. Secrets, keys, IDs and personal contact
> details have deliberately been left out.

---

## 1. Who Jonas is and how he works

- Owner/operator of several products. **Directs AI tools and ships; does not
  hand-write code.** His part of a cycle: approve PRs, run deploys, paste
  workflow files when asked, test on real devices, send screenshots.
  **His screenshots are ground truth.**
- Works largely from a phone. Every PR should end with a copy-pasteable
  deploy/verify block.
- Standing preferences:
  - Ask 3–4 clarifying questions before complex work (checkbox-style), then
    deliver fully.
  - Briefly note automation/repeatability opportunities; suggest when a task
    should become a reusable skill.
  - Default output format is Markdown unless another format is clearly needed.
- Standing authorization (Openlane especially): **finished work gets a PR in
  the same turn, without being asked.** Merging is Jonas's call. Never push
  to `main` directly — `main` deploys.
- Multiple AI sessions often work the same repo at once. Before pushing:
  fetch and merge `main`, read the last ~10 merged PRs, ask "does this change
  a fact my branch assumes?", re-run tests.

## 2. The repositories

{{TABLE: repo | what it is | stack | deploy}}

---

## 3+. One section per repo, in this order: train-crews, Drivelog (DriveLogix), homelogix, openlane-rentals, nuvio-one-ios

For each:
- One paragraph: what it is and who uses it.
- Core concepts / model (5–10 bullets of rules a newcomer would get wrong).
- Recently shipped (from the digest's recent merges).
- Open / in progress (from open-item headings, top few).
- Deploy and gotchas.

## N-1. Shared patterns across all projects

{{Patterns that recur in 2+ repos: field-report triage loop, public API v1,
plant-the-defect verification, canonical storage, etc.}}

## N. Where to look first in each repo

{{repo: the files to read first, by path}}
