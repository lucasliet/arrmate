#!/usr/bin/env bash
# Runs on a fresh runner. Only the base helper and validated evidence are used.
set -euo pipefail
source_dir=$1
trusted=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$source_dir"
if ! python3 "$trusted/publish.py" validate "$source_dir"; then
  # Never publish invalid input or follow artifact links.
  source_dir=$(mktemp -d)
  printf '%s\n' '{"status":"BLOCKED","counts":{},"cases":[],"checks":{}}' > "$source_dir/summary.json"
  EXECUTE_RESULT=failure
fi
live() {
  gh pr view "$PR_NUMBER" --repo "$GITHUB_REPOSITORY" --json state,headRefOid,baseRefName |
    jq -e --arg sha "$HEAD_SHA" '.state == "OPEN" and .headRefOid == $sha and .baseRefName == "main"' >/dev/null
}
if ! live; then echo 'PR no longer current; not publishing'; exit 0; fi
marker="<!-- arrmate-qa:$HEAD_SHA -->"
# Only the workflow bot's own exact marker suppresses duplicate reports.
comment_id=$(gh api --paginate "repos/$GITHUB_REPOSITORY/issues/$PR_NUMBER/comments" | jq -r --arg marker "$marker" '.[] | select(.user.login == "github-actions[bot]" and (.body | startswith($marker))) | .id' | tail -n 1)
gh auth setup-git
storage=$(mktemp -d)
trap 'rm -rf -- "$storage"' EXIT
dest="pr$PR_NUMBER/${HEAD_SHA:0:12}/run-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"
git -C "$storage" init -q -b qa-evidence
git -C "$storage" remote add origin "https://github.com/$GITHUB_REPOSITORY.git"
git -C "$storage" config user.name 'Lucas Oliveira'
git -C "$storage" config user.email 'lucasouliveira@gmail.com'
for attempt in 1 2 3; do
  if git -C "$storage" ls-remote --exit-code origin refs/heads/qa-evidence >/dev/null; then
    git -C "$storage" fetch origin qa-evidence
    git -C "$storage" checkout -B qa-evidence FETCH_HEAD
  fi
  # Reject symlinks in existing evidence storage and avoid replacing prior runs.
  if git -C "$storage" ls-files -s | grep '^120000 '; then exit 1; fi
  mkdir -p "$storage/$dest"
  cp -- "$source_dir"/* "$storage/$dest/"
  git -C "$storage" add -- "$dest"
  if ! git -C "$storage" diff --cached --quiet; then
    git -C "$storage" -c commit.gpgsign=false commit -m "qa: evidence for PR #$PR_NUMBER at ${HEAD_SHA:0:12}"
  fi
  live || exit 0
  if git -C "$storage" push origin HEAD:refs/heads/qa-evidence; then break; fi
  [ "$attempt" -lt 3 ] || exit 1
done
sha=$(git -C "$storage" rev-parse HEAD)
link="https://github.com/$GITHUB_REPOSITORY/tree/$sha/$dest"
status=$(python3 "$trusted/publish.py" report "$source_dir" "$HEAD_SHA" "$link" "$EXECUTE_RESULT" "$storage/report.md")
live || exit 0
if [ -n "$comment_id" ]; then
  gh api --method PATCH "repos/$GITHUB_REPOSITORY/issues/comments/$comment_id" -F "body=@$storage/report.md" >/dev/null
else
  gh pr comment "$PR_NUMBER" --repo "$GITHUB_REPOSITORY" --body-file "$storage/report.md"
fi
[ "$status" = PASS ]
