# QA independente: PR #87

Commit: `adb2692ea49a62401531349b08d09f886e2cb56b`. Linux ARM64, Flutter 3.41.2, apenas dados fictícios.

- `./tool/ci_check.sh`: analyzer sem problemas; 1.898 aprovados, 3 pulados.
- App Linux (debug) aberto com `flutter drive` e verificação de saúde: aprovado.
- Sondas de filme contra servidor HTTP simulado (`qa_probe_test.dart.txt`; copiar para `test/core/services/qa_probe_test.dart` e rodar `flutter test test/core/services/qa_probe_test.dart --plain-name QA-PROBE`): 1 aprovada (controle) e 2 reprovadas (defeitos abaixo).
- Não executado: variante de série das sondas, jornadas de interface ponta a ponta, Web, Android, iOS, macOS e servidores reais.

## Defeitos

1. **Alta. Filme com duas versões é cadastrado e depois falha.** Esperado: recusa antes de qualquer escrita. Observado: 1 POST e `JellyfinLinkFailure.unverified`.
2. **Média. Arquivo extra com caminho não normalizável passa pela verificação prévia.** Pasta com `/library/Title/video.mkv` e `/library/Title\extra.mkv`. Esperado: recusa. Observado: título criado, sem erro. O controle com `/library/Title/extra.mkv` é recusado corretamente. Local: `lib/core/services/jellyfin_import_target.dart`, condição `file != null && ...`; o caminho inválido vira `null` e é ignorado.
