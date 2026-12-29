# Automated code review

The workflow uses the same direct review prompt on both providers (Anthropic
first, z.ai GLM fallback). It does not invoke the marketplace review command,
which could follow its own template or skip a previously reviewed PR.

- Prepare: fetch all paginated PR discussion comments (including minimized
  comments), formal reviews and inline comments; collect linked same-repository
  issue descriptions and exact Git diff. Ordinary discussion and QA evidence
  remain context, not prior code review summaries. Use Opus for a first review
  and Sonnet for follow-ups. A prior complete CI review at an ancestor SHA
  establishes the incremental scope only if its exact comment ID and body digest match a validation receipt stored as a GitHub Actions artifact (30-day retention). Expired, missing, or edited receipts fall back to full scope. Legacy/partial reviews are retained as
  findings context, but the first corrected run reviews the full PR. A
  non-ancestor or missing baseline also requires full scope.
- Review: require the existing Markdown headings and exact HEAD with a scope
  marker and explicit list of reviewed files. The model's declared coverage is
  validated against the actual file set; this is a contract, not independent
  proof of the quality of reasoning. Incomplete or malformed summaries, no
  summary, and wrong commit hashes trigger the fallback.
- Finalize: confirm the new summary is from the CI review bot, matches the
  current open PR HEAD and satisfies the contract before calling GitHub's
  native Outdated mutation on earlier summaries from that bot. Do not hide
  QA evidence, human reviews, or inline threads. A rerun with a valid summary
  for the exact SHA reuses it and retries finalization without spending model
  quota. A failed replacement leaves prior reviews intact.

Workflow/helper edits are tested by the read-only contract job rather than
running modified review code using provider credentials. For normal PRs the
helper comes from the base revision, not the PR.

Run the deterministic regression suite from the repository root:

```sh
python3 -m unittest discover -s tool/code_review -p 'test_*.py' -v
actionlint .github/workflows/claude-code-review.yml
```

After merging the workflow, exercise an owned test PR with a first review,
then a new commit resolving a finding. Verify the actual review template,
previous suggestion status, incremental scope, fallback on invalid output and
native Outdated status. Contract tests do not replace a real provider run.
