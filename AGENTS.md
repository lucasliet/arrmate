# Repository Guidelines

## Project Context & Business Goals

**Arrmate** is a mobile companion application designed for users of self-hosted
media servers, specifically **Radarr** (for movies), **Sonarr** (for TV series)
and **qBittorrent** (for downloads).

- **Objective**: Provide a seamless, efficient, and beautiful mobile interface
  for managing media libraries remotely.
- **Core Features**:
  - **Library Management**: Browse, search, filter, sort, monitor, and delete
    media.
  - **Releases Calendar**: View upcoming movie releases and series episodes.
  - **Activity Monitoring**: Check download queues, history status, and in-progress Jellyfin playback plus the next episode of followed series ('Watching' tab with Continue Watching and Next Up sections, matched to the Radarr/Sonarr library).
  - **Multi-Instance**: Support for managing multiple server instances within
    the same app.
  - **Download Client**: Native qBittorrent integration:
    - **Live Status**: Real-time progress, speed, ETA, and seeds/peers.
    - **Control**: Pause, resume, delete (with optional file deletion), and
      recheck.
    - **Bulk Delete**: Long-press selection in the torrent list with a "Delete
      with files" action (e.g. to clear filtered orphans), guarded by the same
      minimum-seeding-days warning as the library Purge.
    - **Web Sign-In**: In the web build the browser owns the session cookie
      of a username/password login (sent with `withCredentials`, never a
      manual `Cookie` header), so that mode needs qBittorrent served from the
      same domain as the app (reverse proxy). When a login is accepted but the
      following requests are rejected, the app reports that instead of the
      generic "Unauthorized" and stops logging in until the user retries. A
      rejection on a session that already served a request only fails that
      call. A qBittorrent on another origin whose answers the browser cannot
      read (no CORS headers, or CORS without
      `Access-Control-Allow-Credentials: true` and an explicit origin, since
      `*` is refused for requests with credentials) gets its own explanatory
      error, and the app also stops logging in until the user retries. A
      server that does not answer the browser at all (probed with a `no-cors`
      request) stays a plain connection error and keeps being retried.
    - **Add Torrents**: Support for magnet links, HTTP URLs, and .torrent files.
    - **Share Torrents**: The torrent details sheet copies the magnet link
      and exports the `.torrent` file (`torrents/export`, qBittorrent 4.5.0+)
      through the platform save dialog. The export is disabled while the
      client lacks the metadata of a magnet (`has_metadata`, paused ones
      included). A Linux session without a FileChooser portal or a reachable
      session bus gets an explanatory message (`guardFileDialog`), also on backup
      export/import and on picking a `.torrent` to add.
    - **Filters**: View by status (Downloading, Seeding, Paused, Error).
    - **Torrent Import**: Import completed torrent files directly to Radarr/Sonarr
      media library with file mapping and target selection (Movies/Series).
    - **Library Link Status**: Per-torrent badge and filters showing whether the
      torrent backs a library item, lost its media file, is an orphan left after
      the catalog entry was removed, or was downloaded outside the library.
      Cross-seed copies inherit the relation of the torrent Radarr/Sonarr
      actually grabbed — matched by normalized release name, since a cross-seed
      carries a different infohash — and carry a `Cross-seed` badge so the
      inherited link is distinguishable from a direct one.
  - **Search & Sort**: Client-side filtering and sorting for instant library
    navigation.
  - **Add Content**: Search and add new Movies/Series via API lookup, including
    Quality Profile and Root Folder configuration. The preview shown before
    adding lists the cast (plus the crew, the original title and the English
    title for movies, when they differ from the localized one). Radarr and
    Sonarr lookups return no credits, so these come from the public metadata
    servers they use themselves (`api.radarr.video`, `skyhook.sonarr.tv`)
    through `MediaMetadataService`; the preview hides them when the request
    fails. Those servers send no CORS headers, so the web build does not ask
    them and only shows the original title Radarr itself returns.
  - **Import from Jellyfin**: `/settings/jellyfin-import` (System Management,
    or the library add menu when a Jellyfin instance exists) lists the
    Jellyfin movies and series missing from the selected Radarr/Sonarr and adds
    the chosen ones by external id, never by title. Movies need a TMDB or IMDb
    id; series a TVDB, IMDb or TMDB id. Anything else is listed as left out,
    with the reason. Items are added unmonitored unless "Monitor imported
    items" is on, which never inherits the choice saved by the add forms and
    never covers a movie's collection. No search is ever requested. The import
    derives candidate folders from Jellyfin media paths, checks for one exact
    file inventory match under the selected Radarr/Sonarr root, and confirms file records after a rescan. An optional root mapping editor names the Jellyfin source and Radarr/Sonarr destination; it suggests a source root only when declared library locations identify one unambiguous location for the relevant items. A saved explicit mapping is scoped to source ID, target ID and root, and takes precedence when applicable, with no automatic fallback if stale. Existing titles
    are excluded regardless of file status. Only confirmed additions in the
    current import run may be rescanned on retry; existing paths are never changed.
    Multiple distinct files for the same movie or episode and non-normalizable
    visible video paths are rejected before adding the title. Unverified file
    links never count as success. The library
    is read in pages, items are sent one at a time in the Jellyfin name order,
    and a retry sends only the failures with the options of the import. Missing
    profiles or root folders are explained and can be reloaded; no write is
    allowed until both are selected. Leaving during an import preserves it and
    its result; leaving a completed summary closes it and reopening rescans.
    Done closes the summary and returns directly to the matching movie or
    series library; the add menu is conditional on Jellyfin configuration. The
    movie/series flow is shared (`JellyfinImportType`, `JellyfinImportTarget`).
  - **Cast & People**: The preview shown before adding and the movie/series
    details screens list the cast (plus the crew for movies). For library
    movies it comes from Radarr's `/credit`, so it also works on the web;
    series always use `skyhook.sonarr.tv`, since Sonarr exposes no cast, so the
    web build shows none. Tapping a person opens `PersonLibrarySheet` with the
    other movies and series of the library they are credited in. Movies are
    matched by the person's TMDB id (by name when picked from a series) against
    the unfiltered `/credit` response, tied to the library through
    `alternateTitles[].movieMetadataId`. Series are matched by name only: their
    casts are fetched one by one while the sheet is open and kept on the device
    for 30 days (`SeriesCastStore`). On the web only movies are listed.
  - **Automatic Search**: Trigger automatic search for movie releases.
  - **Interactive Search**: Manual release search (torrents/nzbs) with filtering
    and download selection.
  - **Activity History**: View historical events (grabbed, imported, failed,
    deleted) with filtering by event type.
  - **Queue Management**: View active downloads with detailed status, remove
    tasks with blocklist option.
  - **Jellyfin Streaming**: In-app video player (media_kit) streaming directly
    from Jellyfin with automatic library pairing — path-based matching first,
    provider-id fallback, and on-demand library scan when
    Jellyfin has not indexed a file yet. Radarr/Sonarr auto-connector keeps
    Jellyfin's catalog updated on import; it is only set up from the explicit
    "Set Up Library Auto-Update" action, and removing the Jellyfin instance
    deletes the connector, revokes the API key and signs out. Key and
    connector are per device (`Arrmate (<device tag>)` and
    `Arrmate Jellyfin (<device tag>)`), so one device never reuses, deletes
    or revokes another device's; logout only runs for session tokens this
    device signed in (a session restored from a backup is dropped locally).
    A rejected session (401) surfaces as "session expired" in Watch, the
    instance list and the edit screen, which asks for a new login.
    Progress sync ('Continue Watching') requires a user login:
    the Basic Auth username/password is exchanged once for a session token and
    only the token is stored (legacy password instances migrate on load);
    API-key mode streams without watch-state writes.
  - **Notifications**: Real-time push notifications via ntfy.sh integration with
    unique multi-device synchronization, automatic configuration for new
    instances, and background polling (every 30 min) with battery saver mode.
  - **Advanced Management**: View Quality Profiles, System Logs, and Health
    Checks.
  - **Log Access (MCP)**: The Logs screen opens, for 30 minutes and only on
    request, a read-only MCP server (`mcp_dart`, Streamable HTTP) on the local
    network address of the device, so a debugging agent can list, read and
    search the app, Radarr and Sonarr logs. The address is typed by hand
    from the phone, so the only credential is a random 8-character code in the
    path, new in each opening: `http://<ip>:7007/<code>` (another port when that
    one is taken). Requests without the code, from web pages, for other hosts
    and after the time limit are refused. `LogAccessBanner` shows in every
    screen that the access is open and closes it; a route outside the shell must
    wrap its screen in it. The player shows it only with its controls.
    Results go through `LogAccessRedactor`, and searches match the masked text.
    It keeps running while the user navigates the app, holds the screen on, and
    closes on expiry or when the device leaves the network. A suspended app
    answers nothing; the server is recovered on resume. Not offered on the web.
  - **System Management**: Dedicated screen (`/settings/system-management`)
    grouping server tools (logs, health, connection diagnostics, system
    overview, quality profiles), the minimum-seeding-days guard, and app
    maintenance (version history, image cache clearing, settings reset).
  - **Purge**: Removes a movie/series (or season) from the catalog together
    with its media files and source torrents — including cross-seed duplicates
    approved one by one. A season purge also asks, one by one, before deleting
    a pack that holds episodes from seasons outside the purge (a pack fully
    covered by the selected seasons is deleted without asking). Queue items
    and torrents are only touched after the catalog deletion succeeds. With
    "Keep seeding", the queue item of a torrent that stays is removed without
    `removeFromClient`, so Radarr/Sonarr do not delete it from the client. A
    batch purge goes on after an item fails and reports it in
    `PurgeResult.failures`; the catalog lists reload on any failure, since the
    entry may already be gone.
  - **Manual Import**: Match and import files manually from the queue.
  - **Movie & Series Files**: View detailed file metadata (quality, size,
    codecs) and extra files for both movies and series.
  - **Media Torrents**: Movie, series and episode details screens list the
    download-client torrents backing the item — cross-seed duplicates included —
    and open the torrent details sheet for each. The reverse of the
    "Open in library" shortcut offered from the torrent side. The list and the
    purge resolve an item's torrents through the same code
    (`lib/core/utils/media_downloads.dart`: grabbed/imported history plus the
    activity queue), so the screen shows exactly what a purge would delete.
  - **Media History**: View movie-specific and series-specific historical
    events.
  - **Metadata Management**: Delete individual media files with confirmation
    dialogs and error handling.
  - **Edit Media**: Update monitoring, quality profile, root folder, and series
    type settings for movies and series.
  - **Move Files**: Option to physically move files when changing root folder
    during media edit.
  - **Slow Instance Mode**: Configurable extended timeout (90s) for slow or
    remote server connections.
  - **System Status**: Enhanced instance status and version checks.
  - **AI Assistant**: Answers questions about the app from the Markdown skills.
    A free cloud model (shown as "Cloud") is available everywhere; on-device inference
    uses LiteRT-LM models on Android and Apple Intelligence (Foundation Models,
    iOS/macOS 26+) on Apple platforms. Windows, Linux and web are cloud-only.
  - **Guided Onboarding**: First-run coach mark tour, replayable from Settings
    → About → Getting Started. While it runs and a service has no instance
    yet, the screens backed by that service paint inert sample cards so every
    step has a visible target; the samples are never persisted and disappear
    when the tour finishes or is skipped.
  - **Localization**: Interface in English, Brazilian Portuguese and Spanish.
    A fresh install asks for the language on first boot (before the guided
    tour, preselecting the device language); existing installs follow the
    device language. Settings → Appearance → Language switches it at any time
    or returns to the system default. The AI assistant replies in the chosen
    language; server-provided text stays as the server sends it.
  - **Auto-Updater**: Automatic and manual in-app updates via GitHub Releases.
  - **Cloud Backup**: On native platforms, backup and restore of settings,
    preferences and configured instances to the user's Google Drive (private
    appDataFolder), using the Desktop OAuth client and a loopback redirect,
    with manual and debounced automatic backups (~30s after changes). The web
    build offers only local JSON file import and export.
- **Target Audience**: Home lab enthusiasts and media server maintainers who
  value a native mobile experience.

## Project Structure & Module Organization

- `lib/agent`: Local development-only agent HTTP API — loopback server,
  state reader, semantics snapshot, action catalog/executor/validation,
  confirmation tokens, auth lock and redaction (`docs/agent-api.md`).
- `lib/core`: Shared logic, constants, extensions, and utilities, including
  background services (`/services`) and the app language model (`/l10n`).
- `lib/l10n`: ARB translation files and the generated `AppLocalizations`.
- `lib/data`: Data layer including API clients (`/api`) and repository
  implementations (`/repositories`).
- `lib/domain`: Domain layer including models (`/models`) and repository
  interfaces (`/repositories`).
- `lib/presentation`: UI layer organized by feature (`/screens`, `/widgets`,
  `/shared`, `/theme`, `/tour`), Riverpod state in `/providers`, and router
  configuration in `/router`. `/tour` holds the guided onboarding — coach mark
  targets, the sample content shown while it runs, and the providers gating it.
- `packages`: Local Flutter plugins — the vendored `flutter_litert_lm`
  (Android) and `apple_foundation_models` (iOS/macOS Apple Intelligence).
- `assets/images`: Static image assets and icons.
- `assets/assistant/skills`: Markdown skills consumed by the in-app AI
  assistant — keep them in sync whenever a user-facing flow changes.

## Build, Test, and Development Commands

- `flutter pub get`: Install dependencies.
- `flutter run`: Launch the application on a connected device or emulator.
- `flutter test`: Run unit and widget tests.
- `flutter build apk --split-per-abi`: Build release APKs for Android.
- `dart run build_runner build --delete-conflicting-outputs`: Generate code (if
  required by future dependencies).
- `dart run flutter_launcher_icons`: Generate app icons (configured for
  Android).

## Coding Style & Naming Conventions

- **Language**: Dart (Latest SDK).
- **Style**: Follow standard [Effective Dart](https://dart.dev/effective-dart)
  guidelines.
- **Formatting**: Use `dart format .` to ensure consistent formatting.
- **Naming**:
  - Classes: `PascalCase` (e.g., `MovieRepository`).
  - Variables/functions: `camelCase` (e.g., `getMovies`).
  - Files: `snake_case` (e.g., `movie_repository.dart`).
- **Lints**: Adhere to rules defined in `analysis_options.yaml` (based on
  `flutter_lints`).

## Localization Guidelines

- Every user-facing string lives in `lib/l10n/app_en.arb` (the template) with
  its translations in `app_pt_BR.arb` and `app_es.arb`; `app_pt.arb` mirrors
  `app_pt_BR.arb` as the generic Portuguese fallback. Add new keys to all of
  them — `test/l10n/arb_parity_test.dart` fails on missing keys or
  placeholders.
- Code is generated by `flutter gen-l10n` (`l10n.yaml`, run by
  `flutter pub get`) into `lib/l10n/generated/`; commit the generated files.
- Widgets read strings with `context.l10n.<key>`. Code without a
  `BuildContext` uses `ref.read(appLocalizationsProvider)` or receives an
  `AppLocalizations` parameter. The domain layer stays free of l10n: labels
  of domain enums/models are localized by the extensions in
  `lib/presentation/l10n/`.
- Use ICU placeholders and plurals instead of concatenating sentences, and
  never translate log messages, storage keys or names the servers use for
  lookups (e.g. the `Arrmate (<device tag>)` connector names).
- Widget tests pump `MaterialApp` with the delegates from
  `test/helpers/localized_app.dart` and run in English.

### Keeping new features localized

Localization is part of the definition of done: a feature, screen, dialog or
fix that adds or changes user-facing text is not finished until it ships in
English, Portuguese (pt-BR) and Spanish in the same change.

- **Never hardcode user-facing text.** Labels, titles, hints, tooltips,
  semantics labels, snackbars, dialogs, empty/error states, validation
  messages, chips, menu items and notification text all go through
  `AppLocalizations`. A string literal in a widget, provider or service that a
  user can read is a bug, whatever its language.
- **Never write text in a single language.** Do not leave English (or
  Portuguese) copy in the code expecting a later pass, and do not translate
  only some of the three languages. Add the key to `app_en.arb`,
  `app_pt_BR.arb`, `app_es.arb` and `app_pt.arb` together, then run
  `flutter gen-l10n` and commit `lib/l10n/generated/`.
- **Providers and services** that surface a message keep a typed error or an
  English constant and let the UI translate it (see `describeError` in
  `lib/presentation/l10n/error_messages.dart`); never store translated text
  in provider state, or a message already on screen keeps the old language
  after a language change. Notifiers keep a kind enum plus a detail (see
  `BackupMessageKind` and `AssistantErrorKind` in
  `lib/presentation/l10n/provider_messages.dart`, `UpdateErrorKind`) and the
  screen translates it with `context.l10n`. Do not read
  `appLocalizationsProvider` from data providers, it breaks provider tests.
  Pure helpers take an `AppLocalizations` parameter.
- **New domain enums or models** shown to the user get a `localizedLabel` /
  `localizedDescription` extension in `lib/presentation/l10n/`; keep the
  English getters for logs and tests.
- **Counts and dynamic values** use ICU plurals and placeholders, never string
  concatenation or `count == 1 ? 'x' : 'xs'`.
- **Merging or rebasing `main`** can bring in hardcoded English. Before the
  branch is merged, localize every string introduced by the incoming commits
  and re-run the audit below.
- **Review checklist:** `test/l10n/arb_parity_test.dart` passes, and
  `rg "Text\('[A-Z]|(title|label|tooltip|labelText|hintText|message): '[A-Z]" lib/presentation`
  only shows intentional literals (product names such as Radarr, Sonarr,
  qBittorrent, Jellyfin; server-provided text; sample titles in
  `tour_mock_data.dart`).
- Keep `assets/assistant/skills/*.md` in sync with user-facing flows as well;
  the assistant answers in the app language.

## Logging Guidelines

All logging must be meaningful, useful, and secure. We use `LoggerService`
(accessed via global `logger`).

### DO NOT

- Use `print`, `debugPrint` or `stderr`.
- Log sensitive information (API Keys, tokens, passwords). **Mask these values**
  if logging headers or config objects.
- Log generic messages like "Error" without context or stack trace.

### DO

- Use the `[Component]` prefix in all log messages.
  - Good: `[MovieRepository] Fetching movies for instance: 1`
  - Bad: `Fetching movies`
- Use appropriate log levels:
  - `logger.debug`: detailed flow information, API request/response details
    (sanitized), state changes.
  - `logger.info`: high-level events (app started, user logged in, movie added).
  - `logger.warning`: unexpected but handled situations (retries, timeouts).
  - `logger.error`: exceptions that might impact user experience. Always pass
    `error` and `stackTrace`.
- Be consistent with the pattern: `[ServiceName] Action/State: Details` (e.g.,
  `[NtfyService] Connecting to topic: ...`).

## Documentation Guidelines

- **Language**: English (US) for all code comments and documentation.
- **DartDoc**: All public classes, methods, and fields must have DartDoc
  comments (`///`).
  - **Classes**: Describe the purpose of the class.
  - **Methods**: Describe what the method does, its parameters, and return
    value.
  - **Fields**: Describe what the field represents.
- **Comments**: Use `//` for implementation details inside methods if necessary,
  but prefer clean code that explains itself.
- **Formatting**: Keep comments concise and clear. Use referencing (e.g.,
  `[MyClass]`) when referring to other code elements.

## Testing Guidelines

- **Framework**: `flutter_test`.
- **Location**: Mirror the `lib/` structure inside the `test/` directory.
- **Conventions**: Test files should end with `_test.dart`.
- **Running**: Use `flutter test` to execute the suite.

## Versioning & Release Guidelines

- **Versioning**: Follow Semantic Versioning (MAJOR.MINOR.PATCH).
  - Check the latest tag with `git tag --sort=-v:refname | head -5` before creating a new one.
  - **PATCH** (`v1.16.3` → `v1.16.4`): Bug fixes, internal refactors, non-breaking changes.
  - **MINOR** (`v1.16.3` → `v1.17.0`): New features, backwards compatible.
  - **MAJOR** (`v1.16.3` → `v2.0.0`): Breaking changes.
- **Tags**: Always create annotated tags (`git tag -a vX.Y.Z -m "message"`).
- **Force Push**: When the user requests a force push, do NOT pull first — force push directly to overwrite the remote.

## Commit & Pull Request Guidelines

- **Commits**: Use Conventional Commits format (e.g., `feat: add movie details`,
  `fix: resolve connection timeout`).
- **Pull Requests**:
  - Provide a clear description of changes.
  - Link related issues (if any).
  - Include screenshots or recordings for UI changes.

## Architecture Overview

The app follows a Clean Architecture-inspired layered approach:

1. **Data Layer**: Handles API communication (Dio) and data serialization.
2. **Domain/Providers**: Riverpod providers bridge data to UI and handle state.
3. **Presentation**: Screens and Widgets consume providers; minimal business
   logic in UI code.
4. **Services**: Background tasks for notifications and sync.

## Design Guidelines

**See**: @DESIGN_GUIDELINE.md

This file contains comprehensive UI/UX patterns, component templates, and design
system constants for maintaining consistency across the app. Always consult it
before creating new widgets or screens:

- **Design System**: Padding, spacing, border radius, colors
- **Card Patterns**: Grid cards, list tiles, progress cards
- **Bottom Sheets**: Draggable sheets, status badges, error containers
- **Common Widgets**: LoadingIndicator, ErrorDisplay, EmptyState
- **Formatters**: Bytes, durations, dates, custom scores
- **Images**: Cache patterns, placeholders, fallbacks
- **Best Practices**: Spacing rules, theme usage, Riverpod patterns

### Progress and loading feedback

- A spinner alone is appropriate for a short fetch, thumbnail or simple
  control; it is not sufficient feedback for a user-triggered long-running,
  destructive, multi-step or batch operation.
- Use the shared `OperationProgressDialog` for blocking operations, or an
  equivalent inline progress surface when the user can continue working.
  Show the operation title, current stage, observed completed/total count when
  available, item states and the final result. Keep existing content during
  read-only refreshes when possible.
- Progress must be based on observed work, not elapsed time or invented
  percentages. If the server processes one opaque request, show an explicit
  indeterminate waiting stage. Distinguish request accepted from work
  completed on the server. Show recoverable errors, partial results and
  unattempted items separately; never retry destructive writes automatically.
  Offer an explicit **Retry** action when failures are individually
  known and still pending on the original target. Re-read remote state and
  preserve the original options; exclude successes and unattempted items,
  reconfirm destructive writes, and block ambiguous or changed targets. Keep
  the original selection and cumulative outcomes visible across retries,
  including unattempted items; keep unattempted items selected only while the
  original target still matches. A switch between configured primary and
  alternative URLs is not a change of logical instance; use the current
  repository for the same verified configuration without replaying writes.
- Preserve explicit confirmations, prevent accidental duplicate submissions
  and close only the operation's own route. Cancellation must not imply
  rollback when remote work cannot be cancelled.
- Follow the detailed loading policy in `DESIGN_GUIDELINE.md`. For every
  modified user-facing flow, test its real entry point using isolated mocks
  and attach evidence of the in-progress state and final outcome (including
  representative failure/partial results). A screenshot of the shared
  component alone is not evidence for all integrations. Identify any
  unverified flows, and update matching assistant skills and documentation.

## Feature Parity

- **Consistency**: When implementing features for **Movies (Radarr)**, always
  verify if the equivalent feature exists and should be implemented for **Series
  (Sonarr)**, and vice-versa.
- **UI/UX**: Ensure that similar screens (e.g., `MovieDetailsScreen` and
  `SeriesDetailsScreen`) have consistent layouts, actions, and information
  display.
- **Naming**: Use consistent naming conventions for providers, controllers, and
  widgets across both domains (e.g., `movieControllerProvider` vs
  `seriesControllerProvider`).

## Quality Assurance

> [!IMPORTANT]
> **ALWAYS use the Dart MCP Server tools instead of direct shell commands.**
> Direct `flutter` or `dart` CLI commands should NEVER be your first choice. The
> MCP tools provide better integration, structured output, and error handling.

To ensure project stability, every code change or addition MUST be followed by:

1. **Format**: Use `mcp_dart-mcp-server_dart_format` tool.
   - ❌ Do NOT run `dart format .` directly.
2. **Analyze**: Use `mcp_dart-mcp-server_analyze_files` tool.
   - ❌ Do NOT run `dart analyze` or `flutter analyze` directly.
3. **Test**: Use `mcp_dart-mcp-server_run_tests` tool.
   - ❌ Do NOT run `flutter test` or `dart test` directly.
4. **Pub Commands**: Use `mcp_dart-mcp-server_pub` tool for `get`, `add`,
   `upgrade`, etc.
   - ❌ Do NOT run `flutter pub get` or `dart pub add` directly.

## Quality Gate (mandatory before push/tag)

The MCP checks above validate the working tree; they are NOT the CI. The
`Run Tests` workflow (`.github/workflows/run-tests.yml`) additionally runs
`build_runner`, `flutter analyze lib test`, the full `flutter test` suite and
`flutter_launcher_icons` on a pinned Flutter version. A green local MCP check
does not guarantee a green CI run.

> [!IMPORTANT]
> Before ANY push to `main` and ALWAYS before creating/pushing a release tag,
> run the full local CI mirror:
>
> ```sh
> ./tool/ci_check.sh
> ```
>
> Only proceed when it exits zero. If it fails, fix the failure before
> committing, pushing or tagging.

Additionally:

- New or changed user-facing text must already exist in all three languages
  (see **Keeping new features localized**); do not push hardcoded strings.
- After pushing, **watch the workflow runs to completion** (e.g.
  `gh run watch` / GitHub Actions tab) and treat a red run as an unresolved
  task: diagnose via the failed job log, fix, and push again. Never report the
  work as done while a triggered workflow is failing.
- A tag push triggers the `Release` workflow: confirm it succeeds (and the
  release is published) before considering the release done.
- Do NOT amend a commit or move a tag that was already pushed unless the user
  explicitly asks for it.


### MCP Tool Reference

| Action           | MCP Tool                                   | ❌ Avoid          |
| ---------------- | ------------------------------------------ | ----------------- |
| Format code      | `mcp_dart-mcp-server_dart_format`          | `dart format`     |
| Analyze code     | `mcp_dart-mcp-server_analyze_files`        | `dart analyze`    |
| Run tests        | `mcp_dart-mcp-server_run_tests`            | `flutter test`    |
| Get dependencies | `mcp_dart-mcp-server_pub` (command: `get`) | `flutter pub get` |
| Add packages     | `mcp_dart-mcp-server_pub` (command: `add`) | `flutter pub add` |
| Search pub.dev   | `mcp_dart-mcp-server_pub_dev_search`       | browser search    |
| Launch app       | `mcp_dart-mcp-server_launch_app`           | `flutter run`     |
| Hot reload       | `mcp_dart-mcp-server_hot_reload`           | manual restart    |

### MCP Parameter Format

Most MCP tools require a `roots` parameter with **file URI format**:

```json
{
  "roots": [{ "root": "file:///Users/lucas/Projetos/Pessoal/arrmate" }]
}
```

> [!TIP]
> Always use `file://` prefix followed by the absolute path. Never use plain
> paths like `/Users/...` directly.

> [!CAUTION]
> Only fall back to direct CLI commands if the MCP server is unavailable or
> explicitly returns an error indicating a tool limitation.
