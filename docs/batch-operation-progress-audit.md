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

## Explicit retry eligibility

No action is retried automatically. A result offers **Retry failed items** only
when the failed item can be revalidated:

- Movie/series monitoring: re-read the failed entity from the original
  instance, verify its identity, skip if the desired flag is already set, and
  update the fresh entity with the same requested flag.
- Catalog-only deletion without import exclusion: same original instance and
  catalog identity, with renewed confirmation and another read immediately
  before deletion. A typed item-endpoint 404 is confirmed against a fresh successful catalog read of the same server; if both the original catalog ID and external ID are absent, report the item is already absent without resending. If the read fails or the title was re-added, block retry.
- Movie/series file deletion: snapshot identities before the first attempt;
  re-read the failed title and remaining file records, reconfirm, and delete
  only original file IDs still present. An acknowledged deletion is never
  resent; new or changed file records block retry.
- Notification/Jellyfin setup: only failed targets with matching original
  configuration, using existing read-before-create/update connector logic.
  Successful or unattempted targets are excluded.
- Purge (multi-service operations), catalog deletion with files or import
  exclusions, season files (also changes monitoring), and season search
  (command acceptance cannot be verified) have effects the client cannot
  reliably reconcile after an ambiguous error. Show manual verification
  guidance instead of replaying. One opaque server command has no per-item
  result and cannot offer per-item retry.

Retry never means rollback or cancellation. Counts represent acknowledged
or verified outcomes across the original selection. Retrying does not drop previous successes or unattempted rows;
only failed rows can change. The original library selection retains only
never-attempted items after closing the result, and only for the same target.
Destructive retry confirmation names the selected title. A route switch between configured primary and
alternative URLs uses the current repository for the same logical instance;
changes to configured URLs, credentials or identity still block writes.
Do not infer physical filesystem state beyond the server's reported metadata.
