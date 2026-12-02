---
name: ship-build
description: Ship a Homeyo (nuvio-one-ios) TestFlight build: commit and push, dispatch the TestFlight workflow, wait, auto-retry GitHub macOS runner outages, and confirm Apple accepted the upload before reporting. Use whenever code changes should reach the iPad, or when asked to "ship", "build", "run the workflow" or "send a TestFlight build".
---

# Ship a TestFlight build

The TestFlight workflow (`.github/workflows/testflight.yml`, source copy in
`ci/testflight.yml`) is manual-dispatch only. This session's `gh api` can
dispatch it, re-run it, and push workflow files, so Jonas never has to tap
"Run workflow" or paste YAML.

## Steps

1. **Commit first.** Commit all changes with a message that explains *why*
   (the repo's style: what the source does, cited, and any deviation). End
   with the session's attribution lines. Never commit `Vendor/`, secrets or
   `Config.local.xcconfig`.
2. **Update `docs/DEVICE-CHECKLIST.md`.** Add a `### Build N: …` section of
   concrete, one-line, tappable checks for what this build changes (screen
   name, button, what should happen). Build N is the next run number; the
   script prints the real one, so correct the heading afterwards if needed.
3. **Run the script in the background** (it takes 5 to 60+ minutes):
   `.claude/skills/ship-build/ship.sh [branch]`
   It pushes, dispatches, finds the run for HEAD, waits, re-queues up to 3
   times when the job "was not acquired by Runner" (GitHub capacity, keeps
   the same build number), waits 45 s for logs to settle, then prints one of:
   - `RESULT: DELIVERED build 1.0 (N). Delivery UUID: …` (exit 0)
   - `RESULT: FAILED (run #N)` with the `error:` lines (exit 1)
   - `RESULT: RUNNER_UNAVAILABLE …` (exit 3; nothing reached Apple)
4. **Report to Jonas plainly**, one message, no em dashes:
   - Delivered: "Build 1.0 (N) is delivered (UPLOAD SUCCEEDED). It shows in
     TestFlight in about 30 to 50 minutes." Then one action: install it and
     go through the new checklist section.
   - Failed: fix the compile error yourself and ship again; tell him only
     the outcome.
   - Runner outage: say GitHub had no Mac free, that it is not the code, and
     re-run later with `gh api -X POST repos/jonasnicolas/nuvio-one-ios/actions/runs/<id>/rerun-failed-jobs`.

## Rules (from the handover's traps)

- **Never call a build delivered from a green run.** Only the
  `UPLOAD SUCCEEDED` line counts (altool once exited 0 on rejections).
- The build number is the workflow run number; the marketing version
  stays "1.0". A re-run keeps its number, so it never duplicates.
- Check the log lines the script prints: `revoked …` should be only
  "Created via API" development certificates, and MobileVLCKit must show
  `dynamically linked shared library arm64` (thinned) and be embedded.
- If a build is known-bad after upload (for example it would crash at
  launch), say "skip build N" in the checklist and in the report.
- Long silences read as a stall to Jonas: confirm each outcome explicitly.
