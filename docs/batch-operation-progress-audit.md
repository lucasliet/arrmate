# Operation progress audit

The new dialog reports **observed** completions, not elapsed-time estimates.
It blocks accidental dismissal during writes, closes only its own route, and
distinguishes failures from items not attempted. Counted library/season
operations retain a result summary until the user closes it.

| Flow | Progress |
| --- | --- |
| Movies and series library multiselect: delete (with/without files), delete files only, monitor/unmonitor | One row per selected title. Successful requests advance progress; first error stops the existing fail-fast flow. |
| Movies and series library multiselect purge | One row per title; service reports actual successes/failures and continues after an item fails. Existing preflight and confirmations retained. |
| Series seasons multiselect: delete files, automatic search, purge | One row per season. Search completion means the server accepted the command, not that downloads finished. |
| Series seasons multiselect unmonitor | One server-side update, waiting state, no fabricated season completion. |
| Movie/series/season details: delete all files and purge | Waiting stage; the controller returns only the aggregate result, not file-level progress. |
| qBittorrent bulk deletion | One remote request; waiting stage without an invented per-torrent count. Seeding warning, eligible hashes, and existing result semantics retained. |
| Manual queue/torrent import | Waiting stage; one remote command for the submitted files. No invented execution progress. |
| Notification and Jellyfin connector auto-configuration | One row per actual target server; existing result dialogs still report server-specific outcomes. Silent notification setup remains non-modal. |
| Jellyfin library import | Already provides per-item progress and retry. Not changed by this work. |
| Self-update/download | Existing determinate download progress already present. |
| Backups/settings: single save/delete/export/restore, connection tests; torrent add/location/tags/categories/queue options; regular metadata lookup/loading, history, logs, health, posters, playback, calendar and search | Existing local/single-request controls or read-only loading; not converted to artificial batch progress. These flows expose no per-item progress contract. |

No retry is automatic: destructive operations may partially succeed on a
remote server even if the response is lost. Re-read the catalog and select
only outstanding items before explicitly retrying. No additional deletion,
download, import, server mutation or command was introduced by this progress
presentation.
