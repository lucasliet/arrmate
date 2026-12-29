# Jellyfin import — local QA

Commit: `adb2692ea49a62401531349b08d09f886e2cb56b`

- PASS: `bash tool/ci_check.sh` (dependencies, build_runner, analyzer with no issues, 1,898 tests passed, 3 skipped, 0 failed, launcher icon generation).
- PASS: isolated rendered widget checks: movie and series selections each exclude existing catalogue titles, pass the selected explicit root mapping and import two new synthetic titles. Both tests assert only IDs 2 and 3 go to the mocked target, then display the success summary. Six screenshots at 390×844 logical resolution, 780×1688 pixels, using Flutter SDK Roboto and Material Icons.
- PASS: HTTP-mocked target tests cover new title linking, exact media paths and directory ownership, selected root mapping, existing titles excluded even when empty or partial, no PUT or path changes, no duplicate additions, same-run rescan retries after server failure, fresh-run refusal to modify incomplete existing titles.
- BLOCKED: Real Radarr, Sonarr and Jellyfin servers and physical device testing were not used. Render captures use synthetic fake repository data, not actual server results. API-level verification is covered by HTTP mocks.
