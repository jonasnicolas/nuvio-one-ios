#!/usr/bin/env bash
# Dispatch the TestFlight workflow on a branch, wait for it, re-queue on
# GitHub macOS runner outages, and verify Apple accepted the upload.
# Usage: ship.sh [branch]   (default: current branch)
# Exit 0 only when the log shows "UPLOAD SUCCEEDED" (green alone is not proof).
set -uo pipefail
REPO=jonasnicolas/nuvio-one-ios
BRANCH=${1:-$(git rev-parse --abbrev-ref HEAD)}
MAX_RETRIES=${MAX_RETRIES:-3}

api() { gh api "$@"; }

if [ -n "$(git status --porcelain)" ]; then echo "ERROR: uncommitted changes; commit first."; exit 2; fi
git push -q origin "$BRANCH" || { echo "ERROR: push failed"; exit 2; }
HEAD_SHA=$(git rev-parse HEAD)

WF=$(api "repos/$REPO/actions/workflows" --jq '.workflows[]|select(.name=="TestFlight build")|.id')
api -X POST "repos/$REPO/actions/workflows/$WF/dispatches" -f ref="$BRANCH" >/dev/null || { echo "ERROR: dispatch refused"; exit 2; }

# Find the run for this commit (dispatch returns no id).
RUN=""
for _ in $(seq 1 20); do
  sleep 6
  RUN=$(api "repos/$REPO/actions/runs?branch=$BRANCH&event=workflow_dispatch&per_page=5" \
        --jq ".workflow_runs[] | select(.head_sha==\"$HEAD_SHA\") | .id" | head -1)
  [ -n "$RUN" ] && break
done
[ -z "$RUN" ] && { echo "ERROR: run did not appear"; exit 2; }
NUM=$(api "repos/$REPO/actions/runs/$RUN" --jq .run_number)
echo "Run #$NUM ($RUN) for $HEAD_SHA on $BRANCH"

for attempt in $(seq 0 "$MAX_RETRIES"); do
  for _ in $(seq 1 120); do
    STATUS=$(api "repos/$REPO/actions/runs/$RUN" --jq .status)
    [ "$STATUS" = "completed" ] && break
    sleep 30
  done
  sleep 45   # logs are written after the run reports completed
  A=$(api "repos/$REPO/actions/runs/$RUN" --jq .run_attempt)
  JOB=$(api "repos/$REPO/actions/runs/$RUN/attempts/$A/jobs" --jq '.jobs[0].id')
  CONCL=$(api "repos/$REPO/actions/runs/$RUN/attempts/$A/jobs" --jq '.jobs[0].conclusion')
  NOTES=$(api "repos/$REPO/check-runs/$JOB/annotations" --jq '.[].message' 2>/dev/null)
  if [ "$CONCL" = "cancelled" ] && echo "$NOTES" | grep -q "not acquired"; then
    if [ "$attempt" -lt "$MAX_RETRIES" ]; then
      echo "Attempt $A: no macOS runner (GitHub capacity). Re-queuing."
      api -X POST "repos/$REPO/actions/runs/$RUN/rerun-failed-jobs" >/dev/null
      sleep 20
      continue
    fi
    echo "RESULT: RUNNER_UNAVAILABLE after $((MAX_RETRIES+1)) attempts (run #$NUM). Nothing reached Apple."
    exit 3
  fi
  LOG=$(api "repos/$REPO/actions/jobs/$JOB/logs" 2>/dev/null)
  echo "Attempt $A: $CONCL"
  api "repos/$REPO/actions/runs/$RUN/attempts/$A/jobs" --jq '.jobs[0].steps[]? | select(.conclusion!="success" and .conclusion!=null) | "  step \(.name): \(.conclusion)"'
  echo "$LOG" | grep -E "revoked|dynamically linked shared library arm64|error:" | cut -c30-260 | head -25
  if echo "$LOG" | grep -q "UPLOAD SUCCEEDED"; then
    UUID=$(echo "$LOG" | grep -o "Delivery UUID: [0-9a-f-]*" | head -1)
    echo "RESULT: DELIVERED build 1.0 ($NUM). $UUID"
    exit 0
  fi
  echo "RESULT: FAILED (run #$NUM). See the error lines above."
  exit 1
done
