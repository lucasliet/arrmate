# QA - 12e89a8
Mock-only validation (Flutter 3.41.2, Linux x86_64).
- Baseline on adb2692: two newly added provider regressions fail because alternate episode files submit the title; same-path/distinct-episode control passes.
- After: multiple-version movies and episodes rejected before creation; duplicate path accepted; invalid visible paths rejected for Radarr and Sonarr. No add, PUT, rescan for rejected candidates.
- Widget tests assert localized multiple-version failure in movie and series summaries. Screenshot reproduces the actual series preflight with fictional Jellyfin metadata and verifies no catalog submission.
- First full suite: 1,906 passed, 3 skipped, one pre-existing intermittent cache_maintenance_service_test failure (same file reported by QA on #85; unchanged in this PR). Full suite repeated: 1,907 passed, 3 skipped, zero failed. build_runner, analyzer and launcher icon generation passed.
- No physical devices or real servers.

## Baseline reproduction
```
00:00 +0 -1: test/presentation/screens/jellyfin_import/jellyfin_import_provider_test.dart: episode version preflight rejects alternate episode sources before submitting the title [E]
  Expected: empty
    Actual: [1]
00:00 +0 -2: test/presentation/screens/jellyfin_import/jellyfin_import_provider_test.dart: episode version preflight rejects distinct files listed as the same episode [E]
  Expected: empty
    Actual: [1]
00:00 +1 -2: Some tests failed.
```

## Focused validation
```
00:00 +3: test/core/services/jellyfin_import_target_test.dart: verified file linking movie rejects an unnormalizable extra file before any writes
00:00 +4: test/core/services/jellyfin_import_target_test.dart: verified file linking movie rejects multiple movie versions before any writes
00:00 +5: test/core/services/jellyfin_import_target_test.dart: verified file linking movie deduplicates a movie path repeated by its media source
00:00 +14: test/core/services/jellyfin_import_target_test.dart: verified file linking series rejects an unnormalizable extra file before any writes
00:01 +17: test/presentation/screens/jellyfin_import/jellyfin_import_provider_test.dart: episode version preflight rejects alternate episode sources before submitting the title
00:01 +18: test/presentation/screens/jellyfin_import/jellyfin_import_provider_test.dart: episode version preflight rejects distinct files listed as the same episode
00:02 +57: test/presentation/screens/jellyfin_import/jellyfin_import_screen_test.dart: movie explains why multiple file versions cannot be imported
00:05 +78: test/presentation/screens/jellyfin_import/jellyfin_import_screen_test.dart: series explains why multiple file versions cannot be imported
00:22 +119: All tests passed!
```

## Full gate and retry
```
==> flutter pub get
==> build_runner build
  Built with build_runner in 31s; wrote 12 outputs.
==> flutter analyze lib test
No issues found! (ran in 10.1s)
==> flutter test
00:44 +1906 ~3 -1: Some tests failed.
00:44 +1907 ~3: All tests passed!
✓ Successfully generated launcher icons
```

## Screenshot test
```
00:00 +0: captures real preflight failure for alternate episode files
00:00 +1: All tests passed!
```
