---
name: system
description: Logs, acesso MCP aos logs para agente de depuração, health, perfis de qualidade, sobre o app, diagnostics, system overview storage, version history, what's new, offline banner, tela System Management, dias mínimos de seeding, limpar cache de imagens, resetar configurações do app
---

# Sistema

> **Onde tudo fica:** as ferramentas de sistema ficam em uma tela própria, a **System Management** (Configurações → seção "System" → "System Management", rota `/settings/system-management`). Ela é dividida em três seções:
> - **Server:** Logs, Health, Connection Diagnostics, System Overview, Quality Profiles, Import from Jellyfin (também disponível no menu de adicionar Filmes/Séries quando Jellyfin está configurado; detalhes em `movies.md` e `series.md`).
> - **Torrent Protection:** Minimum seeding days.
> - **App Maintenance:** Version History, Clear image cache, Reset app settings.
>
> **Connection Diagnostics**, **System Overview** e **Version History** estão documentados em detalhe em `diagnostics.md`. O **Assistant** não fica nesta tela: ele está direto em Configurações → seção "System" → "Assistant".

## Logs do app e logs do Radarr Sonarr

**Onde fica:** Configurações → seção "System" → "System Management" → seção "Server" → "Logs".

A tela de Logs tem **duas abas** (TabBar no topo):

**AppBar da tela de Logs:**
- **Dropdown de filtro por nível** (na AppBar): opções All, Info, Warn, Error, Debug — selecione para filtrar instantaneamente.
- **Ícone "Clear All"** (visível apenas na aba "App Logs"): limpa todos os logs do app (com confirmação de diálogo).
- **Ícone "Copy All"**: copia todos os logs visíveis para o clipboard (útil para compartilhar com suporte).

**Aba "ARR LOGS":**
- Exibe logs remotos dos **servidores Radarr/Sonarr** conectados.
- Cada entrada mostra:
  - **Timestamp** (data/hora exata).
  - **Nível/Severity** (INFO, WARN, ERROR, DEBUG).
  - **Mensagem** do log.
- **Auto-load/Paginação**: conforme você scroll para baixo, mais logs carregam automaticamente.
- **Pull-to-refresh**: recarrega logs do servidor em tempo real.

**Aba "APP LOGS":**
- Exibe logs **internos do próprio Arrmate**.
- Mesmo formato que Arr Logs.
- Mostra requisições API, erros internos, eventos de ciclo de vida, etc.

**Detalhes de um log (ao tocar em uma entrada):**
- Abre como **DraggableScrollableSheet** (altura de 0.6 a 0.9).
- Seções exibidas:
  - **Time** — data/hora completa.
  - **Level** — nível de severidade.
  - **Logger** — componente que gerou o log.
  - **Message** — mensagem completa em caixa de código.
  - **Exception/Error** — caixa vermelha com stack trace (se presente).
- Cada seção é **copiável** individualmente.

**Observações:**
- Logs são **úteis para diagnóstico** de problemas de conexão, API, importação, etc.
- APP logs revelam erros internos e comportamento do app.
- ARR logs revelam comportamento do Radarr/Sonarr remoto.

## Acesso MCP aos logs para um agente de depuração

**Onde fica:** Configurações → seção "System" → "System Management" → seção "Server" → "Logs" → botão flutuante **"MCP access"**.

Abre por **30 minutos** um servidor MCP no próprio aparelho, para um agente (Claude Code, por exemplo) na mesma rede ler e pesquisar os logs do app, do Radarr e do Sonarr.

**Passo a passo:**
1. Toque em **"MCP access"** e depois em **"Open access"**.
2. Passe para o agente do computador o endereço que aparece, como `http://192.168.0.12:7007/k7m2qx4d`, dizendo que é um servidor MCP HTTP. Os 8 caracteres do fim são o código de acesso e mudam a cada abertura; não há mais nada para configurar. **"Copy address"** copia o endereço.
3. Use o app normalmente: o acesso continua aberto fora da tela de Logs, e uma faixa no topo de todas as telas mostra até que horas, com o botão **"Close"** para encerrar. No player, ela aparece junto com os controles.
4. Para encerrar antes, abra o botão de novo e toque em **"Close access"**.

**Observações:**
- **Só leitura.** Só conecta quem tiver o endereço completo, com o código, e enquanto o acesso estiver aberto.
- O app oculta os endereços, chaves e senhas que reconhece nos logs. Títulos e caminhos de arquivos aparecem.
- Use só em rede de confiança: a conexão é HTTP, sem criptografia.
- O aparelho precisa estar em Wi-Fi ou Ethernet. Trocar de rede encerra o acesso.
- A tela fica ligada enquanto o acesso está aberto. Com o app em segundo plano ou a tela bloqueada, o sistema pode suspender o servidor; ao voltar para o app ele é retomado, se ainda estiver no prazo.
- Não existe na versão web.

## Saúde (health) — checagens e avisos do sistema

**Onde fica:** Configurações → seção "System" → "System Management" → seção "Server" → "Health".

A tela de Health exibe **resultados de health checks** dos servidores Radarr/Sonarr:

**Sem problemas:**
- **Grande ícone de check verde** (✓) no centro.
- Mensagem: "No issues found".

**Com problemas:**
- **Lista de problemas/avisos:**
  - Cada item exibe:
    - **Ícone de severidade:**
      - 🔴 X vermelho = erro (grave).
      - 🟠 ! laranja = aviso (não crítico).
    - **Fonte** (qual instância detectou o problema).
    - **Mensagem descritiva** do problema (ex: "Disk space low", "Download client unreachable").
    - **Link wiki** (quando disponível): toque para abrir no navegador com mais informações.

**Ações:**
- **Ícone de escudo** (Run health check) no topo: toque para executar os health checks manualmente. Antes, o app testa todos os indexadores (se houver alerta de indexador indisponível ou em backoff) e todos os download clients (se houver alerta de download client), igual ao botão de chave inglesa da tela Status do Radarr/Sonarr. Assim, quando o Prowlarr ou o qBittorrent voltam, os alertas somem sem precisar abrir o Radarr/Sonarr.
- **Barra de progresso linear**: aparece enquanto checando.
- Durante o health check, Radarr e Sonarr avançam individualmente pelos testes de indexadores/clientes (quando necessários), solicitação do health check, espera, leitura do status e conclusão ou falha. A barra não estima porcentagem; as etapas e os resultados anteriores ficam na mesma área rolável, inclusive em paisagem com texto ampliado. O ícone de escudo fica desabilitado até o fim. Quando falha apenas a leitura de status, o botão de retry consulta somente aquele servidor, sem relançar o comando.
- **Pull-to-refresh**: recarrega health status.

**Problemas comuns:**
- Espaço em disco baixo na pasta de mídia.
- Pasta não gravável (permissões).
- Download client (qBittorrent, etc) inacessível.
- Indexers falhando.
- Radarr/Sonarr desatualizado.
- Falha de DNS ou conectividade.

**Observações:**
- Health checks rodam automaticamente em background periodicamente.
- Você pode forçar check manual tocando no ícone de escudo.
- Se um indexador ou download client continuar fora do ar, o teste falha e o alerta continua na lista. Como no Radarr/Sonarr, cada teste que falha aumenta o tempo de espera (backoff) daquele indexador ou download client; então, se o Prowlarr ou o cliente ainda estiver fora, espere ele voltar antes de tocar de novo.
- Alertas ajudam a identificar problemas antes que afetem downloads.

## Perfis de qualidade disponíveis nas instâncias

**Onde fica:** Configurações → seção "System" → "System Management" → seção "Server" → "Quality Profiles".

A tela de Quality Profiles lista **todos os perfis de qualidade** configurados nas instâncias:

**Estrutura:**
- **Duas seções separadas:**
  - **Radarr Profiles** (para instâncias Radarr).
  - **Sonarr Profiles** (para instâncias Sonarr).
- Cada perfil mostra:
  - **Ícone** (opcional, indicando tipo).
  - **Nome do perfil** (ex: "1080p", "4K", "Any").
  - **ID** do perfil (número identificador).

**Estado vazio:**
- Se nenhuma instância conectada ou nenhum perfil encontrado:
  - Mensagem: "No profiles found or instance not connected".

**Observações:**
- Perfis são usados quando você **adiciona ou edita** filmes e séries.
- São **obtidos do cache local** do app (sincronizados quando você conecta à instância).
- Refletem a configuração do Radarr/Sonarr remoto.
- Útil para referência rápida de quais qualidades estão disponíveis.

## Sobre o app — versão atualizações e código-fonte

**Onde fica:** Configurações → seção "About".

A seção About exibe **informações sobre o Arrmate**:

**Informações exibidas:**
- **Versão atual** (ex: "v1.16.3").
- **Status de atualização:**
  - 🟢 Check verde: app está atualizado.
  - 📥 Ícone de download: nova versão disponível.
  - ⏳ Spinner: verificando atualizações.
- **Tocar na versão**: verifica manualmente se há atualizações (mostra spinner).
  - Se atualizado: snackbar "App is up to date".
  - Se nova versão: opção para baixar e instalar (OTA).
- **Link "Source Code"** (com ícone de GitHub):
  - Toque para abrir repositório GitHub no navegador (`https://github.com/lucasliet/arrmate`).

**Atualizações automáticas:**
- O app **verifica periodicamente** (a cada inicialização) por novas versões via GitHub Releases.
- Quando disponível, você pode **baixar e instalar diretamente** do app (OTA = Over-The-Air).
- Não requer ir à Play Store ou website.

**Observações:**
- Verificar atualizações manualmente útil se você suspeitar que há nova versão.
- App é open-source; você pode contribuir ou reportar issues no GitHub.

## Proteção de torrents — dias mínimos de seeding

**Onde fica:** Configurações → seção "System" → "System Management" → seção "Torrent Protection" → "Minimum seeding days".

Define um limite de segurança antes de apagar torrents que ainda estão cumprindo tempo de seed no tracker:

- O tile mostra o valor atual à direita (ex: `3d`) e um resumo do que está configurado.
- Tocar abre o diálogo **"Minimum seeding days"** com um campo numérico "Days" (helper: "0 disables the warning") e botões "Cancel" e "Save".
- **0 desativa o aviso** (nenhuma confirmação extra é pedida).

**O que acontece quando um torrent está abaixo do limite:**
- Em um **Purge**, antes de apagar qualquer coisa aparece o diálogo **"Torrents still seeding"** listando os torrents que semearam menos que o mínimo, com três botões:
  - **Cancel** — aborta o purge inteiro (nada é apagado).
  - **Keep seeding** — remove o título e os arquivos, mas **mantém** no qBittorrent os torrents abaixo do limite.
  - **Delete all** (vermelho) — apaga todos os torrents mesmo assim.
- O diálogo avisa que o título sai da biblioteca e os arquivos são apagados **nos dois casos**; a escolha só governa os torrents no qBittorrent.
- Quem escolhe **Keep seeding** não é perguntado depois sobre apagar cópias **cross-seed** nem packs de várias temporadas que semearam menos que o mínimo: eles ficam no qBittorrent de qualquer forma, então o app nem abre o diálogo de confirmação deles. As cópias que já cumpriram o tempo continuam sendo perguntadas.
- Se o título está na **fila** do Radarr/Sonarr e você escolhe **Keep seeding**, o item sai da fila, mas o download dos torrents mantidos continua no qBittorrent.
- Num **Purge em lote**, um item que falha não interrompe os seguintes. O aviso diz quantos foram removidos e qual foi o erro (ex.: `Purged 2 of 3. Failed: ...`), e a lista de filmes ou séries é recarregada, porque o item que falhou pode já ter saído do catálogo.
- Ao remover **um torrent avulso** (Aba Atividade → Torrents → tocar no torrent → "Remove Torrent"), aparece a versão simples do aviso ("Torrent still seeding") com confirmar/cancelar.

**Observações:**
- Só aceita números inteiros de 0 a 60; valores inválidos mostram "Enter a valid number (0 to 60)".
- Útil para não perder ratio em trackers privados ao usar Purge ou remover torrents.

## Manutenção do app — limpar cache de imagens e resetar configurações

**Onde fica:** Configurações → seção "System" → "System Management" → seção "App Maintenance".

- **Clear image cache**: libera o armazenamento usado por posters e imagens em cache. Um snackbar confirma "Image cache cleared". As imagens voltam a ser baixadas conforme você navega pelo app.
- **Reset app settings** (texto em vermelho): abre o diálogo "Reset app settings?" avisando que aparência, modo de visualização e preferências de notificação voltam ao padrão — **as instâncias configuradas são preservadas**. Botões "Cancel" e "Reset" (vermelho). Ao confirmar, snackbar mostra "App settings reset to defaults".
- **Version History**: também fica nesta seção (detalhado em `diagnostics.md`).

## Outras telas do System Management

### Application updates

- Release builds check for newer versions at startup, at most once per day.
  Settings → About → Version forces a check on Android, Windows, Linux, and macOS.
- Android installs the matching APK. Desktop offers **Atualizar e reiniciar**:
  it verifies the release package, closes Arrmate, replaces the application, and
  restarts it while preserving settings and credentials.
- Linux updates require the AppImage release, not a bare Flutter build directory.
  Make it executable with `chmod +x`; use `--appimage-extract-and-run` without FUSE.
- Desktop installation folders must be writable by the current user. A read-only
  or macOS translocated app must be moved to a writable location first.
- Older desktop releases without an updater need one manual upgrade. iOS updates
  remain managed by AltStore, and the web version follows its hosted deployment.

A tela **System Management** também reúne ferramentas de diagnóstico e sistema (documentadas em `diagnostics.md`):

- **Connection Diagnostics** (`/settings/diagnostics`): teste de reachability/latência de cada endpoint, traces de requisições recentes e export de relatório sanitizado (sem credenciais). Útil para investigar erros de conexão.
- **System Overview** (`/settings/system-overview`): armazenamento/disco por instância (com `LinearProgressIndicator`), tamanho da biblioteca (filmes/séries/episódios) e versão do servidor.
- **Version History** (`/settings/version-history`): lista de todas as releases do GitHub, com a versão instalada marcada como "Installed".
- **What's New**: popup automático com o changelog que aparece **uma vez** após cada atualização, com botão "View All Versions" para abrir o Version History.
- **Offline banner**: banner no topo do app (cor `errorContainer`, ícone `cloud_off_outlined`) que indica explicitamente quando o dispositivo está offline, mostrando o timestamp da última conexão e o caveat de imagens em cache.
