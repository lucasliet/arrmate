# Arrmate: A Companion App for Radarr and Sonarr 📺

[![GitHub Release](https://img.shields.io/github/v/release/lucasliet/arrmate?logo=github&label=GitHub%20Release)](https://github.com/lucasliet/arrmate/releases)
[![AltStore](https://img.shields.io/badge/iOS-AltStore-000000?logo=apple&logoColor=white)](https://intradeus.github.io/http-protocol-redirector?r=altstore://source?url=https://github.com/lucasliet/arrmate/releases/latest/download/altstore.json)

Arrmate is a comprehensive companion app designed to work seamlessly with Radarr
and Sonarr, offering a streamlined and user-friendly experience for managing
your media library. With Arrmate, you can easily browse, search, and manage your
movies and series, all in one convenient place. You can also monitor your
downloads with the integrated qBittorrent support. The app is built using
Flutter and utilizes the Riverpod state management library to ensure a smooth
and efficient user experience.

## 📥 Installation

[![Android — Download APK](https://img.shields.io/badge/Android-Download_APK-3DDC84?style=for-the-badge&logo=android&logoColor=white)](https://github.com/lucasliet/arrmate/releases/latest)
[![iOS — Add to AltStore](https://img.shields.io/badge/iOS-Add_to_AltStore-000000?style=for-the-badge&logo=apple&logoColor=white)](https://intradeus.github.io/http-protocol-redirector?r=altstore://source?url=https://github.com/lucasliet/arrmate/releases/latest/download/altstore.json)
[![Web — Open App](https://img.shields.io/badge/Web-Open_App-4285F4?style=for-the-badge&logo=googlechrome&logoColor=white)](https://lucasliet.github.io/arrmate/)

### Android

Download the `.apk` from the
[releases page](https://github.com/lucasliet/arrmate/releases/latest)
(`app-arm64-v8a-release.apk` for 64-bit devices, `app-armeabi-v7a-release.apk`
for 32-bit ones). The app checks for new versions on its own and installs
updates automatically — no store required.

### iOS (AltStore)

Add the Arrmate source to [AltStore](https://altstore.io) and install the app
from there. AltStore handles signing and delivers every update automatically,
so the in-app updater stays disabled on iOS:

> `https://github.com/lucasliet/arrmate/releases/latest/download/altstore.json`

Alternatively, download the `arrmate.ipa` from the latest
[release](https://github.com/lucasliet/arrmate/releases) and sideload it with
AltStore or Sideloadly.

### Web

Arrmate also runs in the browser, served from
[GitHub Pages](https://lucasliet.github.io/arrmate/).

### Desktop

Tagged releases include native Windows, Linux, and macOS bundles. Download
`arrmate-windows-x64.zip`, `arrmate-linux-x64.AppImage`, or `arrmate-macos.zip`
from [Releases](https://github.com/lucasliet/arrmate/releases). Extract the
Windows/macOS archive and run the application. On Linux, make the AppImage
executable with `chmod +x arrmate-linux-x64.AppImage` and run it; without FUSE,
pass `--appimage-extract-and-run`. These packages do not include installers,
distribution signing, or macOS notarization.

Desktop releases check for updates at startup and offer **Update and restart**.
The updater verifies the package's GitHub SHA-256, replaces the complete app,
and restarts it. Keep the app in a directory writable by your user. Existing
desktop versions without this updater require one manual upgrade first.

To build from source, use the corresponding operating system; see
[Desktop development](docs/desktop-development.md) for dependencies and commands.

Web, native desktop, and tablet apps share the same responsive layout,
selected by available content width. Navigation, libraries, details, calendar,
activity, settings, and assistant adapt when the window changes size; see
[Desktop and tablet layout](docs/desktop-tablet-layout.md). Browser CORS rules
do not apply to native requests.

## 📱 Screenshots

| Movies | Series details | Calendar |
| --- | --- | --- |
| ![Movies library](assets/screenshots/movies.png) | ![Series details](assets/screenshots/series_details.png) | ![Release calendar](assets/screenshots/calendar.png) |

## 🚀 Features

- **Library Management**: Browse, search, filter, sort, batch select, and
  manage your movie and series libraries with a native mobile experience.
- **Content Discovery**: Search/add screen opened by the FAB on the Movies and
  Series tabs — it opens straight into that tab's media type and accepts a
  title, a TMDB/IMDb/TVDB ID, or a URL, with debounced lookup, sort, and a
  "Hide already added" filter. The preview shown before adding lists the cast
  (plus crew and the original title for movies) to help identify the title;
  cast and crew are native-only, since the metadata servers send no CORS
  headers for the web build.
- **Media Management**: Delete, monitor/unmonitor in batch, and purge movies or
  series from your library, plus remove individual media files with
  confirmation dialogs.
- **Import Exclusions**: When deleting a movie or series, optionally add it to
  the import exclusion list so it is never re-imported automatically.
- **Season Management (Sonarr)**: Run automatic and interactive season search,
  purge full seasons, and delete season files directly from season details.
- **Safer Purge Flow**: Purge detects cross-seed candidates and requires
  explicit per-torrent approval before deleting duplicates in qBittorrent, and
  it only clears the queue and torrents after the catalog deletion succeeds, so
  a failed purge leaves in-flight downloads untouched.
- **System Management**: A single screen (Settings → System → System Management)
  grouping server tools (logs, health, diagnostics, storage overview, quality
  profiles), the minimum-seeding-days guard, and app maintenance (version
  history, image-cache clearing, settings reset).
- **Download Client Integration**: Full qBittorrent support to view, pause,
  resume, and delete downloads, plus add new torrents via URL or file. The
  torrent details copy the magnet link and export the `.torrent` file.
- **Torrent Import**: Import completed torrent files directly to your
  Radarr/Sonarr media library with file mapping and target selection.
- **Library Link Status**: See at a glance which torrents back an item in the
  library, which were downloaded outside of it, and which are orphans left
  behind after the movie/episode was removed — highlighted and filterable.
  Cross-seed copies inherit the link of the torrent Radarr/Sonarr grabbed
  instead of being flagged as orphans, and say so with a `Cross-seed` badge.
- **Media Torrents**: Movie, series and episode details list the torrents
  backing the item — cross-seed duplicates included — and open the torrent
  details from there, the reverse of jumping from a torrent to its library item.
- **Interactive Release Search**: Find and download specific torrents or NZBs
  directly from the app.
- **Activity & Queue Monitoring**: Track active downloads and historical events
  like grabs, imports, and failures.
- **Import from Jellyfin**: Add the movies and series Jellyfin has and
  Radarr/Sonarr lack, matched by external ID, unmonitored by default and
  without triggering any search. With Jellyfin configured, the library add
  button offers search or import. Done returns to the corresponding library.
  Verify existing file links after scanning;
  automatically match Jellyfin's reported paths under the target root without
  moving the original files. A saved optional root mapping can resolve different mounts; Jellyfin library metadata suggests the source root only when unambiguous, while the destination is labeled Radarr/Sonarr. Mappings are scoped to each Jellyfin/target pair and selected root. Explicit mappings take precedence and are verified before writing. Existing catalog entries are excluded. Ambiguous roots, unexpected or invalid video paths, and multiple file versions of a movie or episode are rejected before adding the title.
- **Manual Import**: Match and import files from the queue with file selection
  and quality mapping.
- **Files & Metadata**: View detailed file information (quality, codecs, size)
  and extra files for movies and series.
- **Media History**: Browse movie-specific and series-specific historical events
  with filtering.
- **Edit Media**: Update monitoring, quality profiles, root folders, and series
  types with optional file moving.
- **Calendar Filters**: Filter the aggregated calendar by instance, media type,
  monitored, premieres, and hide specials, with a one-tap reset.
- **Connection Diagnostics**: Test every configured endpoint for reachability
  and latency, inspect recent request traces, and export a sanitized report.
- **System Overview**: View per-instance disk space and storage usage, library
  sizes, and server versions.
- **Slow Instance Mode**: Extended timeout support (90s) for remote or slow
  server connections.
- **Offline Indicator**: An explicit offline banner with the last-online
  timestamp so you know when data may be stale.
- **Notifications**: Receive real-time push notifications via
  [ntfy.sh](https://ntfy.sh) integration with **unique multi-device
  synchronization**, **automatic configuration**, and **background polling**
  (every 30 min) with optional Battery Saver mode, plus in-app purge event
  notifications for removed torrents.
- **Guided Onboarding**: Built-in setup tour with coach marks on first launch,
  with replay available at Settings → About → Getting Started. While no
  instance is configured the tour fills the library, calendar, and download
  screens with sample cards so every step has a visible target; the samples are
  purely visual and disappear as soon as the tour is finished or skipped.
- **Deep Linking**: Open the app straight to a movie, series, season, episode,
  calendar, activity, search, or settings screen via the `arrmate://` scheme.
- **What's New & Version History**: A changelog popup after each update, plus a
  browsable version history pulled from GitHub Releases.
- **Multi-Instance Support**: Manage multiple Radarr and Sonarr server instances
  simultaneously.
- **Advanced Monitoring**: View real-time system logs, health checks, and
  quality profiles.
- **AI Assistant**: Help with app features, troubleshooting, and navigation
  guidance using a free cloud model on every platform, plus
  on-device AI: LiteRT-LM models (Gemma) on Android and Apple Intelligence on
  iOS, iPadOS and macOS.
- **Auto-Updater**: Support for automatic and manual in-app updates via GitHub
  Releases.

## 🛠️ Tech Stack

- **Flutter**: Framework used to build the seamless and efficient native mobile
  experience.
- **Riverpod**: Utilized for robust and efficient state management throughout
  the application.
- **Dio**: Used for making high-performance HTTP requests to Radarr and Sonarr
  APIs.
- **SharedPreferences**: Employs local persistence for settings, filters, and
  notification state.
- **ntfluttery**: Client library for ntfy.sh push notifications.
- **Flutter Local Notifications**: Handles local push notifications for download
  and system events.
- **Go Router**: Utilizes a declarative routing system for smooth navigation
  between features.
- **LiteRT-LM & Apple Foundation Models**: Power the on-device AI assistant on
  Android and on Apple platforms, respectively.
- **Package Info Plus & OTA Update**: Powering the automated in-app update
  system.

## 💻 Usage

To use Arrmate, follow these steps:

1. **Configure Connections**: Enter your Radarr, Sonarr and qBittorrent API keys
   and server URLs in the settings to sync your media library.
2. **Explore Media**: Browse through your movies and series with posters,
   metadata, and status indicators.
3. **Search & Filter**: Use the search functionality to find specific titles or
   filter content by availability and quality.
4. **Remote Management**: Update monitoring status, trigger searches, and manage
   your library settings directly from the app.

## 🔔 Push Notifications

Arrmate supports real-time push notifications via [ntfy.sh](https://ntfy.sh):

1. Open **Arrmate** > **Settings** > **Notifications**.
2. Tap **Setup Push Notifications** to generate your unique topic.
3. Tap *_Auto-configure _arr instances__ to automatically set up webhooks in all
   your connected Radarr/Sonarr servers.
4. **Done!** Arrmate uses a unique naming scheme `Arrmate (suffix)` to ensure
   multiple devices can coexist on the same server without overwriting each
   other's settings.

> [!TIP]
> Once notifications are enabled, any new instance you add to Arrmate will be
> **automatically configured** with the required webhooks.

## 🔗 Deep Links

Arrmate registers the `arrmate://` URI scheme (with a native Android
`intent-filter`) so external apps, shortcuts, or `adb` can jump straight to a
specific screen. Both the host form (`arrmate://movies/123`) and the
authority-less form (`arrmate:///movies/123`) are supported.

| Route | Example |
| --- | --- |
| Movie details | `arrmate:///movies/<id>` |
| Series details | `arrmate:///series/<id>` |
| Season details | `arrmate:///series/<id>/season/<n>` |
| Episode details | `arrmate:///series/<id>/season/<n>/episode/<id>` |
| Calendar | `arrmate:///calendar` |
| Activity | `arrmate:///activity` |
| Discover | `arrmate:///discover?type=movie` (or `type=series`; defaults to `movie`) |
| Search | `arrmate:///search?q=<term>&type=movie` |
| Settings (and sub-screens) | `arrmate:///settings`, `arrmate:///settings/system-management`, `arrmate:///settings/diagnostics`, `arrmate:///settings/system-overview`, `arrmate:///settings/version-history`, … |
| Instance editor | `arrmate:///settings/instance/<id>` |

Unsupported links are rejected rather than navigating with a zeroed identifier.

## 🤝 Contributing

To contribute to Arrmate, please follow these steps:

1. **Fork the Repository**: Fork the Arrmate repository using Git.
2. **Create a Branch**: Create a new branch for your feature or bug fix.
3. **Make Changes**: Make the necessary changes to the code.
4. **Submit a Pull Request**: Submit a pull request to the main repository.

## 📝 License

Arrmate is licensed under the [MIT License](./LICENSE).
