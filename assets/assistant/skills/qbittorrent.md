---
name: qbittorrent
description: Listar/pausar/retomar torrents, excluir vários torrents com arquivos (seleção em lote), adicionar torrent, import torrent, filtros, alternative URL failover local externa
---

# qBittorrent

> **URL local + externa:** assim como Radarr/Sonarr, o qBittorrent aceita uma **Alternative URL** (LAN + URL externa) com failover automático. Veja `instances.md` → seção "Alternative URL".

## qBittorrent — listar pausar retomar e remover torrents

**Onde fica:** Aba Atividade → aba "Torrents" (terceira aba; só aparece se um qBittorrent estiver configurado em Configurações → Instances — ou enquanto o tour inicial estiver rodando, para o tour poder explicar a aba).

A aba Torrents mostra **todos os torrents do qBittorrent** configurado:

**Estrutura visual:**

**Toolbar (topo):**
- **Campo de busca** "Search torrents" (sempre visível): filtra pelo nome do torrent em tempo real; o X limpa a busca.
- **Botão de ordenação** (ícone de sort): abre menu com as opções **Activity** (padrão: ativos primeiro, depois ordem alfabética), **Added date**, **Progress**, **Size**, **Download speed**, **Ratio**, **Seed time** e **Name**.
- **Botão de direção** (↑/↓ ao lado do sort): alterna entre ascendente e descendente (padrão: descendente).
- **Botão de filtros** (ícone de funil; ganha um badge quando há filtro ativo): abre o sheet **"Torrent filters"** com:
  - **Status** (chips de seleção única): **All** — todos os torrents; **Downloading** — downloads ativos; **Seeding** — 100% completos fazendo upload; **Paused** — pausados; **Error** — com erro.
  - **Library link** (só aparece se houver Radarr/Sonarr configurado): **All**, **Orphan** (baixado pelo Radarr/Sonarr mas o item saiu do catálogo), **File removed** (item no catálogo, arquivo apagado), **In library** (sustenta um filme/episódio da biblioteca), **Not in library** (baixado por fora).
  - **Category** (chips de múltipla seleção; só aparece quando algum torrent da lista tem categoria): mostra torrents pertencentes a pelo menos uma das categorias selecionadas do qBittorrent.
  - **Tags** (chips de múltipla seleção; só aparece quando algum torrent da lista tem tag): mostra torrents que carreguem pelo menos uma das tags selecionadas.
  - **Remember filters** (toggle): mantém busca, filtros e ordenação salvos para as próximas sessões.
  - Botões **"Clear filters"** (limpa sem fechar) e **"Apply"** (aplica e fecha).
- **Clear**: botão de texto que aparece ao lado do funil quando há busca ou filtro ativo; limpa busca e filtros (a ordenação é mantida).
- **Contador de resultados** (canto direito): "N torrents", ou "N torrents · M hidden" quando filtros estão escondendo itens.
- **Cross-seed:** cópias cross-seed do mesmo release têm infohash diferente, então o Radarr/Sonarr só conhece uma delas. As outras herdam o mesmo vínculo (aparecem em **In library** ou **File removed**, não mais como **Orphan**) por comparação do nome do release. O casamento é só pelo nome normalizado (minúsculas, sem espaços nas pontas): pasta de download, tamanho e tracker são ignorados.
- **Depois da importação:** o vínculo sobrevive à saída do item da fila. Ele é reconstruído pelo histórico do Radarr/Sonarr: pelo evento de *grab* e, quando não houve grab (torrent adicionado à mão no cliente e importado depois), pelo evento de importação — os dois carregam o mesmo infohash.

**Lista de torrents:**
- **Cada torrent (card/tile):**
  - **Ícone colorido** à esquerda (nuvem com download/upload indicando ação).
  - **Título/Nome** do torrent em bold.
  - **Barra de progresso linear** mostrando % de conclusão (ex: 45% completed).
  - **Status** em badge colorido (Downloading, Seeding, Paused, Error).
  - **Badge de vínculo com a biblioteca** (quando há Radarr/Sonarr configurado): mostra o título do filme/episódio vinculado (ex: "Severance · S01E05"), ou "File removed", "Orphan", "Not in library". Torrents **órfãos** ganham borda e fundo em vermelho para destacar que só o torrent sobrou.
  - **Badge "Cross-seed"** ao lado do badge de vínculo quando a relação foi herdada de um torrent irmão com o mesmo nome de release (chip neutra em cinza; a cor do vínculo fica só no badge de status da biblioteca).
  - **Chips de categoria e tags** (quando o torrent tem categoria ou tags no qBittorrent): chips neutras em cinza — a categoria com ícone de pasta e cada tag com ícone de etiqueta — exibidas entre o status e o badge de vínculo. A cor fica reservada para os badges de status e vínculo com a biblioteca.
  - **Seed time** (⏱, quando o torrent já semeou): há quanto tempo está semeando (ex: "2d 5h").
  - **Velocidades** (se ativo):
    - ⬇️ Download speed (ex: "2.5 MB/s").
    - ⬆️ Upload speed (ex: "1.2 MB/s").
  - **Pull-to-refresh** (arrastar para baixo) para atualizar lista em tempo real.

**Estado vazio:**
- Sem torrents no cliente: "No Torrents — Add a new torrent to start downloading" com botão "Add Torrent".
- Com torrents mas nenhum correspondente à busca/filtros: "No torrents match the current filters" com botão "Clear filters".
- **Exceção durante o tour inicial:** se o tour estiver rodando sem qBittorrent configurado, a aba mostra **torrents de exemplo** sob o aviso "Sample content shown during the tour". Eles não abrem detalhes, não representam downloads reais e somem — junto com a própria aba — assim que o tour é concluído ou pulado.

**Ações:**
- **Tocar em um torrent:** abre um **sheet (TorrentDetailsSheet)** com:
  - **Header:** nome do torrent, status badge, botão close.
  - **Progress section:**
    - Barra de progresso expandida com % e ETA.
    - "X% completed" e "ETA: Xd Xh Xm" (se em download).
  - **Stats grid (2 colunas):**
    - "Total Size", "Downloaded", "Uploaded", "Ratio".
    - Se ativo: "DL Speed", "UL Speed".
    - "Seeds", "Leechers" (peers conectados).
    - "Seed Time" (quando o torrent já semeou): tempo acumulado de seeding (ex: "3d 4h"), útil para conferir a regra de dias mínimos de seeding antes de remover.
  - **Information section:**
    - "Added On", "Category", "Save Path", "Hash".
    - "Tags": as tags do torrent como chips (ou "None").
  - **Media Library section** (se o vínculo for conhecido):
    - Faixa colorida com o status do vínculo e a explicação (órfão aparece em vermelho).
    - Nota em itálico quando o vínculo veio de um cross-seed (mesmo nome de release, infohash diferente).
    - "Media" e "Instance" quando o item é conhecido.
    - Botão "Open in library" que troca para a instância de origem e abre o filme/episódio. O botão não aparece quando a ficha foi aberta a partir da própria tela da biblioteca.
  - **Actions section:**
    - Se paused: botão azul "Resume".
    - Se ativo: botão laranja "Pause".
    - Botão "Recheck" (ícone de sync) para verificar integridade.
    - Botão "Files" (ícone de pasta) para listar e gerenciar arquivos.
    - Botão "Move" (ícone de seta) para solicitar mudança de localização no disco; exibe origem, destino e progresso indeterminado do envio. Durante o envio, a folha permanece aberta mesmo se arrastada; erros continuam visíveis no formulário. O aceite da solicitação não confirma conclusão física — verifique no servidor.
    - Botão "Trackers" abre um sheet com os announce URLs do torrent (host, status, seeds/leechers/peers, tier e mensagem de erro) e as linhas DHT, PeX e LSD. A URL completa pode ser selecionada para copiar.
    - Botão "Copy Magnet" copia o magnet link do torrent para a área de transferência e fecha a ficha. Fica desabilitado se o servidor não informar o magnet.
    - Botão "Export .torrent" baixa o arquivo `.torrent` do qBittorrent e abre o diálogo de salvar do sistema (no navegador, inicia o download). Requer qBittorrent 4.5.0 ou mais novo; em versões anteriores a ação falha com erro. O botão fica desabilitado enquanto o qBittorrent não tem os metadados de um magnet, mesmo com o torrent pausado (o arquivo `.torrent` ainda não existe). No Linux sem um portal de desktop (ex.: `xdg-desktop-portal-gtk`) ou sem o barramento de sessão D-Bus, o app avisa que a janela de arquivos do sistema não está disponível; o mesmo vale para exportar e importar backup e para escolher um `.torrent` ao adicionar.
    - Se 100% completo: botão "Import to Media Library" (para importar para Radarr/Sonarr).
    - Botão "Remove Torrent" (texto em vermelho, destrutivo).

- **Confirmação de ações destrutivas:**
  - "Remove Torrent?" dialog com checkbox "Also delete files on disk".
  - Botões: "Cancel" e "Remove" (em vermelho).

**Observações:**
- O qBittorrent precisa estar configurado em Configurações → Instances para que essa aba apareça.
- A lista atualiza em tempo real conforme torrents progridem.
- Para remover vários torrents de uma vez (ex.: todos os órfãos), use a seleção em lote — veja a seção abaixo.

## Excluir vários torrents com arquivos — seleção em lote, limpar órfãos

**Onde fica:** Aba Atividade → aba Torrents → **pressionar e segurar** um torrent da lista.

**Passo a passo:**
1. Abrir Atividade → aba **"Torrents"**.
2. (Opcional) Filtrar a lista — por exemplo, funil → **Library link → Orphan** para ver só os torrents órfãos (o item saiu do Radarr/Sonarr e só o torrent sobrou).
3. **Pressionar e segurar** um torrent: ele fica destacado (borda e fundo na cor primária) e a tela entra em modo de seleção.
4. No modo de seleção:
   - O topo troca a busca/ordenação/filtros por um cabeçalho **"N selected"** com **X** (sai da seleção) e **Select all** (seleciona todos os torrents **visíveis** com os filtros atuais).
   - **Tocar** em um torrent marca/desmarca (não abre os detalhes).
   - O botão "+" some e aparece a barra inferior com **"Delete with files"** (vermelho).
5. Tocar **"Delete with files"** → diálogo **"Delete N torrents"** → **Confirm**.
6. **Aviso de seeding (mesma regra do Purge da biblioteca):** se algum torrent selecionado semeou menos que o mínimo de dias configurado em Configurações → System Management (padrão 20 dias), aparece o diálogo **"Torrents still seeding"** listando esses torrents e o tempo semeado:
   - **Cancel** — não exclui nada e mantém a seleção.
   - **Keep seeding** — exclui só os que já cumpriram o mínimo; os outros continuam no qBittorrent com seus arquivos.
   - **Delete all** — exclui todos os selecionados.
   - Com o mínimo em 0 dias o aviso não aparece.
7. Durante a exclusão, o diálogo indica que está aguardando a resposta do qBittorrent. A API processa o lote numa chamada só, sem progresso por torrent disponível. Snackbar confirma, ex.: **"Deleted 3 torrents and files"** ou **"Deleted 2 torrents and files (kept 1 still seeding)"**. A seleção é limpa ao final; cancelar qualquer um dos diálogos mantém a seleção, e uma exclusão que falha (nada foi removido) também a mantém para tentar de novo.

**Observações:**
- A exclusão remove o torrent do qBittorrent **e apaga os arquivos do disco** (não há opção de manter arquivos neste fluxo; para isso use "Remove Torrent" no sheet de detalhes de um torrent).
- Só os torrents selecionados **e visíveis** são excluídos: um torrent selecionado que some da lista (filtro, remoção pelo qBittorrent) não é afetado.
- Cópias cross-seed compartilham os arquivos com o torrent irmão; apagar uma delas com arquivos pode deixar a outra sem arquivos. Selecione as duas se a ideia é limpar o release inteiro.

## Adicionar torrent — magnet URL ou arquivo .torrent

**Onde fica:** Aba Atividade → aba Torrents → botão "+" (FAB no canto inferior direito).

**Passo a passo:**
1. Abrir Atividade → aba **"Torrents"**.
2. Tocar no botão **"+"** (FAB redondo no canto inferior direito).
3. Um **sheet (AddTorrentSheet)** abre com título "Add Torrent".
4. **Seção "Source":**
   - **Opção 1 — URLs (magnet ou HTTP):**
     - Campo de texto com placeholder "Paste magnet links or HTTP URLs here\nOne per line".
     - Pode colar múltiplas URLs, uma por linha.
   - **Opção 2 — Arquivo .torrent:**
     - Botão "Select .torrent File".
     - Abre picker de arquivo; selecione um arquivo `.torrent` do dispositivo.
     - Ao selecionar, mostra card com nome e caminho do arquivo.
     - Toque no X para desselecionar e voltar para modo URLs.
   - **Nota:** Você deve fornecer **pelo menos uma fonte** (URL OU arquivo); não pode deixar vazio.

5. **Seção "Options":**
   - **Save Path** (opcional): campo de texto para caminho customizado.
     - Se deixado vazio, usa padrão do qBittorrent.
   - **Category** (opcional): campo com autocomplete.
     - Toque para sugerir categorias existentes no qBittorrent.
   - **Tags** (opcional): campo com autocomplete para adicionar múltiplas tags.
     - Separe tags com vírgula.
   - **Start Paused** (toggle, padrão OFF): se ON, torrent inicia pausado.

6. Tocar **"Add Torrent"** (botão azul no rodapé).
7. Exibe progresso indeterminado durante envio e atualização da lista. Não é possível fechar a folha arrastando durante essas etapas; uma recusa aparece no formulário. Snackbar informa o aceite da solicitação, não o download; caso a lista não atualize, atualize antes de tentar novamente.
8. Sheet fecha e você volta à lista de torrents.

**Validação:**
- Se deixar Source vazio: snackbar "Please provide URLs or select a .torrent file".
- Se arquivo for inválido: snackbar "Failed to add torrent: [erro]".

**Observações:**
- Magnet link: `magnet:?xt=urn:btih:...` (copie direto de sites de torrents).
- HTTP URL: link direto para arquivo `.torrent` (ex: `http://example.com/file.torrent`).
- Arquivo local: arquivo `.torrent` no dispositivo ou nuvem sincronizada.

## Importar torrent completo para Radarr ou Sonarr — torrent import

**Onde fica:** Aba Atividade → Torrents → tocar em torrent 100% completo → botão "Import to Media Library".

**Passo a passo:**
1. Abrir Atividade → aba **"Torrents"**.
2. Tocar em um torrent que esteja **100% completo** (status "Seeding" ou barra de progresso em 100%).
3. Um **sheet (TorrentDetailsSheet)** abre.
4. Scroll para localizar o botão **"Import to Media Library"** (azul, tonalizado).
5. Tocar **"Import to Media Library"**.
6. Um novo **sheet (TorrentImportTargetSheet)** abre com título "Select Target":
   - **Duas abas:**
     - **Movies:** lista de filmes no Radarr (searchable).
     - **Series:** lista de séries no Sonarr (searchable).
   - **Campo de busca:** toque para buscar pelo nome do filme/série.
   - Selecione o filme ou série de destino tocando nele.

7. Um terceiro **sheet (TorrentImportFilesSheet)** abre com título "Import to [Movie/Series]":
   - **Cabeçalho:** nome do filme/série selecionado.
   - **Lista de arquivos** do torrent:
     - Cada arquivo mostra: nome, qualidade detectada, tamanho.
     - Checkboxes para selecionar quais arquivos importar (geralmente todos pré-selecionados).
     - **Mapeamento automático** aparece (ex: "Season 2, Episode 5" para séries).
   - **Botão "Import"** (azul, topo-direito): importa arquivos selecionados.

8. Tocar **"Import"** para confirmar. Um diálogo de progresso indeterminado mostra que aguarda a resposta do servidor, que processa os arquivos em uma única chamada sem contagem observável.
9. Snackbar confirma **"X file(s) imported successfully"**.
10. Sheets fecham e você volta à lista de torrents.

**Observações:**
- O botão "Import to Media Library" **só aparece quando o torrent está 100% completo**.
- Os arquivos são escaneados automaticamente na pasta do torrent (savePath).
- Qualidade, tamanho e grupo de release são detectados automaticamente.
- Você pode selecionar apenas alguns arquivos se o torrent contiver múltiplos itens.
- Após import, o torrent permanece no qBittorrent; você pode deletá-lo manualmente depois.
- A importação **copia** os arquivos (hardlink, quando o Radarr/Sonarr estão configurados para isso e a pasta de download está no mesmo filesystem da biblioteca) — nunca move. O torrent continua semeando os mesmos arquivos.
- O infohash do torrent vai como download id, então o item importado continua vinculado ao torrent na lista (badge **In library**) depois da importação.

## Filtrar e ordenar torrents — busca, status, vínculo e sort

**Onde fica:** Aba Atividade → Torrents → toolbar acima da lista.

**Busca:**
- Campo "Search torrents" filtra pelo nome do torrent em tempo real.

**Filtros (sheet "Torrent filters", aberto pelo botão de funil):**
- **Status:**
  - **All** — todos os torrents (sem filtro).
  - **Downloading** — torrents em download ativo (status "Downloading").
  - **Seeding** — torrents 100% completos fazendo upload ("Uploading" ou "Stalled UP").
  - **Paused** — torrents pausados (inclui downloads pausados e seeds pausadas).
  - **Error** — torrents com erro ("Error", "Missing Files").
- **Library link** (só com Radarr/Sonarr configurado): All, Orphan, File removed, In library, Not in library.
- **Category** (múltipla seleção): chips com as categorias do qBittorrent presentes nos torrents carregados; um torrent passa no filtro se pertencer a **qualquer uma** das categorias selecionadas. A seção fica oculta quando nenhum torrent tem categoria.
- **Tags** (múltipla seleção): chips com as tags presentes nos torrents carregados; um torrent passa no filtro se tiver **qualquer uma** das tags selecionadas. A seção fica oculta quando nenhum torrent tem tag.
- **Remember filters** — salva a configuração (busca, filtros e ordenação) para as próximas sessões.
- Toque em **Apply** para aplicar e fechar; **Clear filters** limpa sem fechar.

**Ordenação (botão de sort):**
- **Activity** (padrão) — torrents ativos primeiro, depois ordem alfabética.
- **Added date** — data de adição. **Progress** — % concluído. **Size** — tamanho. **Download speed** — velocidade de download. **Ratio** — razão de upload/download. **Seed time** — tempo acumulado de seeding. **Name** — ordem alfabética.
- O botão ↑/↓ ao lado alterna ascendente/descendente.

**Comportamento:**
- O botão de funil ganha um **badge** quando há busca ou filtro ativo; o botão **Clear** aparece ao lado e limpa tudo (menos a ordenação).
- O contador à direita mostra quantos torrents estão visíveis e quantos os filtros esconderam.
- Se nenhum torrent corresponde: "No torrents match the current filters" com botão "Clear filters".

**Observações:**
- O filtro "Downloading" é útil para monitorar downloads em andamento; o "Error" para diagnosticar problemas.
- A ordenação é aplicada imediatamente ao selecionar no menu (não precisa de Apply).
