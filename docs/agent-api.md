# API local do agente

API HTTP local e exclusiva de desenvolvimento que expõe o estado da aplicação
e ações tipadas para automação (scripts, testes de ponta a ponta e futuras
pontes MCP). Não é uma API de produção: só sobe em builds de depuração de
desktop, escuta apenas em loopback e usa um bearer token efêmero por execução.

## Habilitação e inicialização

O entrypoint `lib/main_agent.dart` só inicia com **ambas** as condições:

- `kDebugMode` verdadeiro (build de perfil ou release recusa e sai com código
  `2`, imprimindo o sentinel `arrmate-agent-v1`);
- `--dart-define=ARRMATE_AGENT_API=true`.

Plataformas suportadas: Linux, macOS e Windows (builds nativos desktop). Web e
mobile recusam com o mesmo sentinel. Em CI, builds de release são verificados
para garantir que o binário não contém `arrmate-agent-v1`.

```sh
flutter run -d linux -t lib/main_agent.dart \
  --dart-define=ARRMATE_AGENT_API=true
```

Variáveis de ambiente:

- `ARRMATE_AGENT_INFO_FILE`: caminho do arquivo de conexão. Quando ausente,
  usa `agent_info.json` no diretório de suporte da aplicação.
- `ARRMATE_AGENT_LOCALE`: fixa o idioma (`en`, `es`, `pt`/`pt-BR`) para
  execuções automatizadas.

O servidor liga em `127.0.0.1:0` (porta efêmera) e grava no arquivo de conexão
`{"port": <porta>, "token": "<64 hex>"}`. O token vive apenas em memória e no
arquivo protegido; nunca é registrado em log.

### Arquivo de conexão e limitação de arquivo obsoleto

`AgentConnectionFile` recusa sobrescrever qualquer arquivo, diretório ou link
simbólico já existente no caminho de destino.

- Em POSIX (Linux/macOS), o diretório pai é ajustado para `0700` (exceto raízes
  temporárias compartilhadas como `/tmp`), o arquivo é criado em diretório
  temporário privado `0700` com `chmod 600` antes de qualquer escrita e
  publicado atomicamente por hard link exclusivo.
- No Windows não há modos POSIX `0600`/`0700`; a proteção depende da ACL padrão
  do perfil do usuário e da criação exclusiva do arquivo.

O desligamento normal (`SIGINT`, `SIGTERM`, saída do app, `AgentServer.stop`)
apaga o arquivo. Se o processo morrer de forma abrupta, o arquivo obsoleto
permanece e uma nova execução falha ao iniciar; remova manualmente o arquivo
antes de subir novamente (o smoke Linux faz isso automaticamente).

## Arquitetura

Todo o código fica em `lib/agent/`:

- `agent_server.dart`: servidor HTTP, validações de transporte, autenticação
  Bearer e roteamento; liga `AgentServer` ao `ProviderContainer` e ao
  `GoRouter` vivos da aplicação.
- `agent_state_reader.dart`: monta `/v1/health` e `/v1/state` (rota, aba,
  subtab, providers, erros recentes redigidos e snapshot semântico).
- `agent_semantics_snapshot.dart`: extrai modal, snackbar, seleção e rótulos
  visíveis da árvore de semântica do Flutter.
- `agent_action_catalog.dart` / `agent_action_validation.dart`: catálogo JSON
  Schema publicado em `/v1/actions` e validação central dos parâmetros contra
  esse catálogo antes do despacho. Chaves desconhecidas (incluindo objetos
  aninhados com `additionalProperties: false`), tipos, obrigatórios, enums e
  limites são rejeitados com `400 invalidParams`.
- `agent_actions.dart`: `AgentActionExecutor`, que executa as ações sobre os
  providers/repositórios existentes, aplica as regras de negócio e traduz
  erros de serviços externos (`ApiError`) em `AgentError` tipados.
- `agent_confirm_store.dart`: tokens de confirmação em memória, uso único,
  TTL de 60 s, vinculados a ação, instância qBittorrent ativa, fingerprint
  SHA-256 da configuração efetiva do destino (endpoint, tipo, credenciais e
  cabeçalhos, sem segredo em texto claro), `minimumSeedingDays`, alvos
  normalizados em minúsculas e parâmetros explícitos. `peekBound` permite
  pré-validação sem consumir; `consume` valida e queima o token em caso de
  divergência de contexto.
- `agent_qbittorrent_auth_lock.dart`: trava por instância após credencial
  recusada pelo qBittorrent; impede novas tentativas automáticas até troca de
  instância ou `torrents.retryAuth`.
- `agent_provider_cache.dart`: assinaturas `autoDispose` com TTL curto (30 s)
  para leituras consistentes sem manter providers vivos indefinidamente.
- `agent_connection_file.dart`: escrita/publicação/remoção do arquivo de
  conexão.
- `agent_redaction.dart`: redação de segredos (tokens, chaves, senhas,
  `magnet:`) aplicada a mensagens de erro, estado e logs expostos.
- `agent_error.dart`: catálogo de códigos e erros HTTP tipados.
- `agent_dtos.dart` e `agent_constants.dart`: serialização de DTOs e
  constantes compartilhadas (sentinel, limites, TTLs, `pageSize` padrão de
  `history.list` = 25).

## Segurança de transporte e autenticação

Cada requisição passa, em ordem, por:

1. Vínculo exclusivo em loopback e verificação do endereço remoto loopback
   (`403 forbidden`);
2. rejeição de qualquer cabeçalho `Origin` (`403 forbiddenOrigin`);
3. validação estrita do cabeçalho `Host` como `127.0.0.1:<porta>` ou
   `localhost:<porta>` (`403 forbiddenHost`);
4. autenticação `Authorization: Bearer <token>` com comparação em tempo
   constante (`401 unauthorized`). O token nunca é aceito em query string;
5. roteamento e validação do corpo: `POST` exige
   `Content-Type: application/json` (`415 unsupportedMediaType`), corpo JSON
   objeto limitado a 1 MiB (`413 payloadTooLarge`; excesso também é detectado
   durante o streaming) e UTF-8/JSON válidos (`400 invalidParams`).

O código `401 unauthorized` é reservado a falha na autenticação do próprio
agente (Bearer inválido/ausente). Quando um serviço configurado (Radarr,
Sonarr, qBittorrent, Jellyfin) recusa as credenciais do usuário, a resposta é
`502 upstreamUnauthorized` com `retryable: false`; para o qBittorrent a trava
de autenticação acrescenta `details.cachedAuthLock = true` e `instanceId`.
Ações qBittorrent presas pela trava só são liberadas por `torrents.retryAuth`.

Todas as respostas levam `X-Arrmate-Agent: arrmate-agent-v1`,
`Cache-Control: no-store` e `Content-Type: application/json`. Erros seguem o
formato:

```json
{"code": "<código>", "message": "<mensagem redigida>", "retryable": false, "details": {}}
```

## Endpoints

### `GET /v1/health`

Prontidão leve. Retorna `ok`, `ready`, `routerMounted`,
`firstFrameRendered`, `agentVersion` (sentinel) e `stateVersion`. `ready`
exige roteador montado e primeiro frame renderizado. Outros métodos retornam
`405 methodNotAllowed`.

### `GET /v1/state`

Instantâneo estruturado somente leitura:

- `route`, `tab`, `subtab`, `availableSubtabs`, `tourActive`;
- `modal`, `snackbar`, `snackbarVisible`;
- `selection`: `active`, `count`, `selectedLabels`;
- `providers`: resumo de instâncias (total, por tipo, instância ativa,
  `credentialsUnreadable`), configuração (`minimumSeedingDays`) e resumos das
  listas da tela atual (status, contagem, `hasError`), sem disparar chamadas
  de rede novas em providers `autoDispose` inativos;
- `stateVersion`, `isLoading`, `inFlightRequests`, `recentErrors` (até 20
  entradas de warning/error/fatal redigidas);
- `semantics`: árvore semântica que é a base de `modal`, `snackbar` e
  `selection`.

`stateVersion` é um contador monotônico em memória por processo do servidor:
incrementa quando o primeiro frame é renderizado, quando a rota muda e após
mutações de estado bem-sucedidas. Não é persistido nem compartilhado entre
execuções; serve para detectar avanço de estado desde uma leitura anterior.

### `GET /v1/actions`

Retorna `agentVersion` e `actions`, o catálogo estático de ações com
descrição, `destructive` e `inputSchema` JSON Schema. O executor valida os
parâmetros contra esse mesmo catálogo, incluindo `additionalProperties:
false`, e aplica o `pageSize` padrão anunciado em `history.list` (25, máximo
100).

### `POST /v1/actions/{name}`

Executa a ação `name` com o objeto JSON de parâmetros no corpo. Resposta `200`:

```json
{"action": "<name>", "result": {}, "state": {}}
```

`state` é a leitura completa de `/v1/state` após a ação. Ação desconhecida ou
caminho inválido retorna `404 notFound`; nome com barras ou vazio é rejeitado.

Ações disponíveis: `navigate.tab`, `navigate.back`, `navigate.route`,
`activity.subtab`, `movies.list`, `series.list`, `calendar.list`,
`queue.list`, `watching.list`, `torrents.list`, `torrents.retryAuth`,
`history.list`, `instances.add`, `torrents.pause`, `torrents.resume`,
`torrents.delete`, `torrents.remove` e `queue.remove`.

Comportamentos relevantes:

- **Tradução de erros externos**: `UnauthorizedError` → `502
  upstreamUnauthorized`; `TimeoutError` → `504 timeout` (retryable);
  `ConnectionError` → `502 actionFailed` (retryable); demais `ApiError` →
  `502 actionFailed` (não retryable). Mensagens sempre redigidas.
- **Pausa/retomada**: `torrents.pause` e `torrents.resume` recarregam a lista
  atual, normalizam os hashes para minúsculas, rejeitam hashes ausentes com
  `404 notFound` e `details.missingHashes` e aguardam o estado reportado pelo
  qBittorrent (comparação de hash sem diferenciar maiúsculas/minúsculas).
- **Remoção destrutiva em duas etapas**: `torrents.delete`, `torrents.remove`
  e `queue.remove` exigem `confirmToken` de uso único, vinculado também ao
  fingerprint da configuração efetiva do destino (editar URL, credenciais ou
  tipo da instância, ainda que o ID local seja preservado, invalida o token).
  `queue.remove` monta o plano a partir de uma leitura atual da fila do
  destino, sem reutilizar dados em cache do provider de atividade quando a
  consulta falha, e revalida o fingerprint e a identidade do item antes de
  emitir o token e de novo antes de remover. Falha de leitura, dado
  desatualizado, mudança de destino ou identidade divergente não emitem
  confirmação nem executam a remoção.
  Na segunda etapa, `minimumSeedingDays`, instância e cliente efetivos são
  relidos imediatamente após o recarregamento assíncrono de torrents, antes de
  consumir o token e antes de remover. O segundo passo de
  `torrents.remove` pré-valida o token vinculado, recarrega os torrents atuais
  e rejeita antes de consumir o token quando o torrent sumiu (`404 notFound`
  com `missingHashes`) ou passou a ficar abaixo de `minimumSeedingDays` sem
  aviso anterior (`400 invalidParams` com `needsSeedingWarning`,
  `requiresNewConfirmation` e `newBelowThresholdHashes`). Para concluir, é
  necessário emitir novo passo 1 com o aviso atualizado.
- **Histórico**: `history.list` pagina com `pageSize` padrão 25 (1–100),
  isolado por instância, com `cursors` opcionais. Para continuar, reenvie os
  `cursors` da resposta anterior: eles trazem só as instâncias com página a
  carregar, e as ausentes não são consultadas de novo.

## Semântica e limitações

- `captureSemanticsSnapshot` é somente leitura: não clica, rola nem altera a
  UI. Seleção de conteúdo considera nós marcados como selecionados, mas ignora
  abas (`SemanticsRole.tab` e `SemanticsRole.tabBar`) para que uma
  `NavigationBar` ou `TabBar` ativa não seja confundida com seleção em massa
  de itens.
- Nós obscurecidos ou em subárvore redigida não expõem rótulos; a árvore é um
  instantâneo do que o Flutter expõe via acessibilidade, podendo variar entre
  plataformas e versões do Flutter.
- A API não tem TLS nem exposição de rede; destinam-se exclusivamente a
  loopback e builds de debug. Não há garantia de estabilidade de contrato
  além do catálogo publicado em `/v1/actions`.
- No Windows, o arquivo de conexão não recebe `0600`/`0700`; a proteção é a
  ACL do perfil do usuário.
- O smoke de ponta a ponta em Linux real (`tool/e2e/agent_smoke.py` requer
  build desktop Linux com `xvfb-run`) cobre o fluxo completo; suítes Dart em
  `test/agent/` cobrem transporte, segurança, ações, redação, semântica e
  regras de confirmação sem depender de serviços externos.
