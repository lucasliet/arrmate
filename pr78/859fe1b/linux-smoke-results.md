# PR 78 — Linux agent smoke, commit 859fe1b

Execução direta no display: saída 0. Dados fictícios de mock; resultados por etapa:

| Etapa | Resultado |
|---|---|
| `start_mock_lab` | PASS |
| `boot_and_health` | PASS |
| `security_guards` | PASS |
| `actions_catalog` | PASS |
| `instances_add` | PASS |
| `navigate_all_tabs` | PASS |
| `navigation_guards` | PASS |
| `read_actions` | PASS |
| `activity_subtabs` | PASS |
| `torrents_pause_resume` | PASS |
| `qbittorrent_auth_lock_retry` | PASS |
| `queue_remove_two_step` | PASS |
| `torrents_remove_two_step` | PASS |
| `torrents_bulk_delete_two_step` | PASS |
| `vault_key_file_chmod_600` | PASS |
| `restart_vault_persistence` | PASS |

Execução com `DISPLAY` ausente e `xvfb-run`: saída 1 após 14 etapas aprovadas.
Mensagem: `Agent info file was not removed on graceful shutdown`. As etapas de permissões do cofre e reinício não foram executadas nesse modo.
