---
name: movies
description: Adicionar/detalhes/editar/deletar filme, discover busca por título ID URL TMDB IMDb, deletar arquivo, purge (remover filme + arquivos + torrents no qBittorrent), importar do Jellyfin, import exclusion, buscar release
---

# Filmes

## Adicionar filme — buscar e cadastrar no Radarr

**Location:** **Movies** → **"Add movie"** in the wide toolbar, or **"+"** in the bottom-right corner on compact layouts. With Jellyfin configured, choose **Search for a movie** or **Import from Jellyfin**. Without Jellyfin, both open **Discover** in movie mode directly.

> **Shortcut:** Choose **Search for a movie** in the add menu when Jellyfin is configured; otherwise the add control opens Discover directly. See the discovery section below for title, ID, or URL search.

**Passo a passo:**
1. Open **Movies** in bottom navigation or the sidebar.
2. Select **"Add movie"** in the wide toolbar, or the **"+"** floating button on compact layouts. If Jellyfin is configured, choose **Search for a movie**.
3. Abre a tela **Discover** com AppBar "Add Movie" e ícone **X** ("Close") à direita para sair.
4. No campo **"Search"**, digite o título do filme (ex: "Inception", "The Matrix").
5. A busca roda sozinha com debounce enquanto você digita; pressionar Enter dispara a busca imediatamente.
6. **Resultados aparecem com:**
   - Poster thumbnail no lado esquerdo.
   - Título do filme.
   - Subtítulo com ano e nota TMDB (ex: "2010 · 8.4"), ou "No rating" quando não há nota.
   - Filmes que **já estão na biblioteca** mostram um ✅ **check verde** no lugar do chevron; tocar neles **abre o filme na biblioteca** em vez de adicionar.
7. Tocar em um resultado ainda não adicionado.
8. Abre a etapa **"Movie Preview"** (AppBar com esse título e seta de voltar): poster grande, "Título (Ano)", linha com certificação · duração · gêneros, sinopse e botão **"Configure Addition"**.
9. Tocar em **"Configure Addition"** para abrir a etapa final (AppBar com o título do filme, seta de voltar e botão **"Add"** à direita):
   - **Monitor:** dropdown com "Movie", "Movie + Collection" ou "None" (escolher "None" adiciona o filme sem monitorar).
   - **Minimum Availability:** dropdown com opções:
     - Announced (filme anunciado mas ainda não lançado).
     - In Cinemas (lançado em cinemas).
     - Released (lançado em qualquer formato).
   - **Quality Profile:** dropdown listando perfis de qualidade do Radarr (ex: "1080p", "4K").
   - **Root Folder:** dropdown com pastas destino do Radarr (ex: "/movies", "/media/movies").
   - **Tags:** chips das tags da instância (aparece só quando o Radarr tem tags cadastradas). A lista é relida do servidor ao abrir o formulário, então uma tag criada depois do teste de conexão também aparece.
10. Tocar **"Add"** no canto superior direito (mostra uma barra indeterminada com o envio da solicitação e, após aceite, a atualização da biblioteca).
11. Snackbar confirma "Movie added successfully" e a lista volta a atualizar automaticamente.

**Observações:**
- O aceite da inclusão no Radarr não confirma download do arquivo. Se a atualização da biblioteca falhar após o aceite, atualize a lista antes de tentar novamente.
- A busca automática de releases no Radarr depende da configuração do Radarr (pode ser imediata ou agendada).
- Se faltar quality profile ou root folder, o app avisa "Please select a movie, quality profile, and root folder" e não envia.
- Use a **seta de voltar** de cada etapa para revisar a escolha anterior.

## Adicionar via Discover — busca por título ID ou URL

**Location:** **Movies** → **"Add movie"** in the wide toolbar, or **"+"** in the bottom-right corner on compact layouts. With Jellyfin configured, choose **Search for a movie** or **Import from Jellyfin**. Without Jellyfin, both open **Discover** in movie mode directly.

**Discover** opens in the media type of the originating library. Use **"Add movie"** / **"Add series"** in wide toolbars or **"+"** in compact layouts. Choose the search option when the add menu appears. To change media type, open the other library first. Search accepts titles, identifiers, and URLs.

**Layout da tela:**
- **AppBar** com título "Add Movie" e ícone **X** ("Close").
- Campo **"Search"** com exemplos no hint (`Interstellar, tmdb:157336, imdb:tt0816692`).
- Dropdown **"Sort"** e chip **"Hide already added"** logo abaixo (empilhados em telas muito estreitas).

**Como buscar:**
- **Por título:** digite o nome (ex: "Dune") — a busca tem debounce e roda automaticamente enquanto você digita.
- **Por ID TMDB/IMDb:** cole o identificador (ex: `tt10366206`, o ID numérico do TMDB).
- **Por URL:** cole um link do IMDb ou TMDB — o app extrai o ID embutido na URL e faz o lookup.

**Resultados:**
- Cada resultado mostra poster, título, ano e nota.
- Resultados que já estão na sua biblioteca aparecem marcados como existentes.
- Use o chip **"Hide already added"** para ocultar itens que você já tem.
- Use o **dropdown "Sort"** para reordenar por relevância, data ou avaliação.

**Adicionar:**
- Toque em um resultado para abrir o "Movie Preview" e depois "Configure Addition" (Monitor, Minimum Availability, Quality Profile, Root Folder, Tags) — mesmas etapas do fluxo padrão.
- Em seguida, toque em **"Add"** no canto superior direito.

**Identificar o filme no "Movie Preview":**
- Abaixo do título aparece **"Original title: …"** quando o título original difere do título localizado, e **"English title: …"** quando o título em inglês difere dos dois. Se forem iguais, nada é exibido.
- Depois da sinopse aparecem as seções **"Cast"** (elenco, com foto, nome e personagem) e **"Crew"** (equipe, com diretores e roteiristas primeiro e a função de cada um), em fileiras roláveis na horizontal.
- Elenco, equipe e título em inglês vêm do servidor público de metadados do Radarr (`api.radarr.video`), consultado direto pelo app. Sem acesso a ele, a prévia continua funcionando só com pôster, título e sinopse. Na versão web essas seções não aparecem: o navegador não consegue ler esse servidor (sem CORS), então o app nem faz a consulta. O título original continua aparecendo, porque vem do próprio Radarr.

**Tocar em uma pessoa (elenco ou equipe):**
- Funciona na prévia antes de adicionar e na tela de detalhes. Abre uma folha **"In your library"** com os **outros** filmes e séries da sua biblioteca em que a pessoa aparece; o título de origem fica de fora.
- Tocar em um resultado abre os detalhes dele; voltar retorna para onde você estava.
- O Sonarr não informa elenco, então na primeira vez o app consulta série por série no servidor público de metadados, mostrando **"Checking the cast of your series: X of Y"**. A barra usa a quantidade real de séries verificadas sobre o total, incluindo falhas; os resultados aparecem aos poucos e ficam guardados no aparelho por 30 dias. Fechar a folha pausa a consulta; ela continua na próxima abertura.
- Séries são comparadas só pelo nome, então homônimos podem aparecer juntos. Só o elenco conta para séries, não a equipe.
- Na versão web, só filmes são listados.

**Observações:**
- O tipo de mídia do Discover vem do parâmetro `type` do deep link: `arrmate:///discover?type=movie` ou `arrmate:///search?q=<termo>&type=movie` (o padrão é `movie` quando o parâmetro é omitido).
- A extração de ID funciona para os formatos de URL mais comuns do IMDb e TMDB.

## Importar do Jellyfin — filmes que faltam no Radarr

**Onde fica:** Configurações → seção "System" → "System Management" → seção "Server" → **"Import from Jellyfin"**, ou na aba **Filmes** → botão **+ / Add movie** → **Import from Jellyfin** (aparece quando há uma instância Jellyfin).

1. A aba **Movies** lê a biblioteca do Jellyfin aos poucos e lista só o que ainda não está no Radarr.
2. Escolher **Quality Profile** e **Root Folder**, marcar os itens (ou **"Select all"**) e tocar em **"Import N items"**.
3. No fim aparece o resumo. **"Retry failed items"** reenvia só os que falharam, com as mesmas opções. **"Done"** retorna à biblioteca de filmes com os itens atualizados.

**Observações:**
- A importação usa o ID externo (TMDB ou IMDb), sem busca por título. Itens sem ID compatível ficam em **"items left out"**, com o motivo. Um filme que só tem TVDB aparece como sem ID compatível, porque o Radarr não aceita esse ID.
- Os itens entram **sem monitoramento**. **"Monitor imported items"** vem sempre desligado, mesmo que a última adição manual tenha sido monitorada. Ligar monitora só o filme, nunca a coleção. Com ele ligado, o Radarr pode baixar o item quando surgir um lançamento.
- A importação associa os arquivos físicos existentes sem mover, copiar ou baixar nada. O aplicativo verifica os caminhos automaticamente. Se montagens diferentes impedirem a correspondência, use o remapeamento opcional de raízes, com origem Jellyfin e destino Radarr/Sonarr claramente identificados. A raiz do Jellyfin é sugerida apenas quando a configuração da biblioteca permite verificá-la sem ambiguidade; caso contrário, informe o prefixo da biblioteca, não o caminho de um título. O mapeamento salvo é editável por par de servidores e raiz de destino. O aplicativo verifica os arquivos visíveis e os registros após a varredura; caminhos ambíguos, conflitos ou arquivos não reconhecidos são falhas, não sucessos. Títulos que já existem no catálogo são excluídos, mesmo sem arquivos. Uma tentativa interrompida pode repetir a verificação apenas dos títulos confirmadamente adicionados na mesma execução. Pastas com vídeos extras ou caminhos inválidos, raízes do sistema de arquivos e filmes ou episódios com múltiplas versões de arquivo são recusados antes de cadastrar o título.
- Se a pasta já pertence a outro título no Radarr, o item falha com **"This folder already belongs to …"** e nada é duplicado nem alterado. Em geral o Radarr baixou o arquivo errado ou o Jellyfin identificou o título errado: confira os dois e corrija a origem antes de tentar de novo.
- A data de adição de novos títulos é a do momento da importação, não a do Jellyfin.
- Sair da tela durante a importação não interrompe o envio; o resumo continua lá na volta. Sair após concluir o envio fecha o resumo, e reabrir a tela consulta a biblioteca de novo.
- Se não houver pasta raiz ou perfil de qualidade, configure a opção no servidor e toque em Retry; a importação fica desativada até que ambas estejam disponíveis.

## Detalhes do filme — sinopse arquivos histórico ações

**Onde fica:** Aba Filmes → tocar em qualquer filme (no grid ou na lista).

Ao tocar em um filme, abre a tela **MovieDetailsScreen** com layout em scroll vertical:

**AppBar (topo expansível):**
- **Fanart** (imagem de fundo grande) que encolhe conforme você scroll para baixo.
- **Ícone de voltar** (seta) no canto superior esquerdo.
- **5 ícones de ação** no canto superior direito (da esquerda para direita):
  1. **Refresh & Scan** (ícone `manage_search`) — tooltip "Refresh & Scan" — dispara rescan do arquivo no Radarr.
  2. **Automatic Search** (ícone `travel_explore`) — tooltip "Automatic Search" — dispara busca automática de releases.
  3. **Interactive Search** (ícone `troubleshoot`) — tooltip "Interactive Search" — abre sheet de releases disponíveis para seleção manual.
  4. **Monitor Toggle** (ícone `bookmark` preenchido / `bookmark_border`) — tooltip "Monitor" ou "Unmonitor" — alterna monitoramento do filme.
  5. **Menu** (ícone ⋮ PopupMenuButton) — opções:
     - **"Edit"** → abre MovieEditScreen.
     - **"Delete files"** (ícone `delete_sweep`) → apaga todos os arquivos do filme em disco, mas mantém o filme cadastrado no Radarr. Fica **desabilitado** (acinzentado) quando o filme não tem nenhum arquivo baixado.
     - **"Delete"** → abre diálogo de confirmação com título "Delete Movie?", checkbox "Delete files from disk" (opcional), botões "Cancel" e "Delete" (vermelho).
     - **"Purge"** (ícone `delete_forever`, texto vermelho) → remove tudo (catálogo + arquivos + torrents fonte no qBittorrent, incluindo duplicatas cross-seed) para liberar o espaço em disco usado por dados com hardlink. Ver seção "Purge filme — remover tudo (Radarr + qBittorrent)".
- Título do filme fica visível no topo conforme scroll.

**Poster e informações principais:**
- **Poster** no lado esquerdo. Toque abre o poster em tela cheia: pinça, roda do mouse para cima ou scroll do trackpad aumentam o zoom até 4×; rolar para baixo no mínimo (1×) não reduz. Fechar volta aos detalhes.
- **Título** em bold.
- **Ano** de lançamento.
- **Nota/Rating** (ex: 8.5/10 de fontes como IMDb ou TMDB).
- **Gêneros** (tags coloridas: "Action", "Sci-Fi", etc).
- **Badges de status** (coloridos e destacados):
  - "Downloaded" (verde) — arquivo completo presente.
  - "Missing" (vermelho) — monitorado mas sem arquivo.
  - "Unmonitored" (cinza) — não está em monitoramento.

**Seções abaixo (scroll):**

**1. Overview:**
- Sinopse/resumo do filme.
- Runtime (duração em minutos).
- Links externos (IMDb, TVDb, TheMovieDb) se disponíveis — toque para abrir no navegador.

**Cast e Crew:**
- Depois das informações do filme aparecem **"Cast"** (elenco) e **"Crew"** (equipe), em fileiras roláveis na horizontal. Os dados vêm do próprio Radarr, então também aparecem na versão web.
- Toque em uma pessoa para ver outros títulos dela na sua biblioteca (ver "Tocar em uma pessoa").

**2. Files & Metadata:**
- Se houver arquivo baixado, lista exibe:
  - **Arquivo principal** com:
    - Codec de vídeo (ex: H.264, H.265/HEVC).
    - Resolução (ex: 1080p, 2160p/4K).
    - Tamanho em bytes (formatado, ex: 2.5 GB).
    - Áudio (codec e canais, ex: AAC Stereo, DTS 5.1).
  - **Arquivos extras** (legendas, trailers, making-of, etc) listados abaixo.
  - Ícone de **lixeira** ao lado de cada arquivo para deletar (requer confirmação).
- Se não houver arquivo: exibe "No files" ou similar.

**3. Torrents:**
- Só aparece quando há uma instância qBittorrent configurada.
- Lista os torrents do cliente que sustentam este filme, resolvidos pelo histórico do próprio filme (eventos **Grabbed** e **Imported**) e pela fila do Radarr, casados com os infohashes do qBittorrent. É a mesma resolução usada pelo Purge, então a lista mostra exatamente o que um Purge do filme apagaria.
- Inclui as cópias **cross-seed** do mesmo release (mesmo nome, infohash diferente), marcadas com o badge "Cross-seed".
- Cada card é igual ao da aba Atividade → Torrents (nome, progresso, status, velocidades). Tocar abre a ficha de detalhes do torrent, onde é possível pausar, retomar, rechecar, ver arquivos e peers.
- Nessa ficha o botão "Open in library" não aparece — você já está na tela do filme.
- Se nada for encontrado: "No torrents in the download client".

**4. History:**
- Lista de eventos específicos do filme (filtro por tipo, se houver):
  - **Grabbed** (amarelo): release foi capturada e enviada ao cliente de download.
  - **Imported** (verde): arquivo foi importado com sucesso à biblioteca.
  - **Failed** (vermelho): falha no download ou import.
  - **Deleted** (cinza): arquivo foi deletado.
- Cada evento mostra timestamp relativo (ex: "2 hours ago").
- Toque em um evento para ver detalhes completos.

**Botões de ação (AppBar — 5 ícones no canto superior direito):**
1. **Refresh & Scan** (ícone `manage_search`): dispara rescan do arquivo no Radarr.
2. **Automatic Search** (ícone `travel_explore`): dispara busca automática de releases no Radarr.
3. **Interactive Search** (ícone `troubleshoot`): abre sheet de releases disponíveis para seleção manual (grab).
4. **Monitor Toggle** (ícone `bookmark`/`bookmark_border`): alterna monitoramento do filme (ON ↔ OFF).
5. **Menu ⋮** (PopupMenuButton):
   - **"Edit"**: abre MovieEditScreen para editar qualidade, pasta, monitoramento, etc.
   - **"Delete files"**: apaga todos os arquivos do filme em disco (filme continua no Radarr). Desabilitado quando não há arquivos.
   - **"Delete"**: abre diálogo "Delete Movie?" com checkbox "Delete files from disk" (opcional), botões "Cancel" e "Delete" (vermelho).
   - **"Purge"** (vermelho): remove catálogo + arquivos + torrents fonte no qBittorrent (incl. cross-seed). Libera espaço de dados com hardlink.

**Observações:**
- A seção Files mostra todos os arquivos associados; é possível deletar arquivos individuais sem deletar o filme.
- O histórico permite rastrear como o filme foi adquirido e importado.
- Se não houver ações possíveis (ex: filme já baixado e monitorado), alguns botões podem estar desabilitados.

## Editar filme — monitoramento qualidade pasta raiz disponibilidade

**Onde fica:** Tela de detalhes do filme → botão "Edit" ou menu ⋮ → "Edit".

**Passo a passo:**
1. Abrir detalhes do filme (tocando no filme na lista).
2. Tocar em **"Edit"** (ícone de lápis) ou acessar via menu ⋮.
3. Abre a tela **MovieEditScreen** com campos editáveis:

**Campos disponíveis:**
   - **Monitored:** toggle ON/OFF.
     - ON (padrão): o Radarr busca ativamente releases.
     - OFF: o Radarr ignora o filme até reativar.
   - **Minimum Availability:** dropdown com opções (Announced, In Cinemas, Released).
     - Define a partir de qual estágio o Radarr baixa releases.
   - **Quality Profile:** dropdown com perfis do Radarr (ex: "1080p", "4K").
     - Altera preferência de qualidade para futuras buscas.
   - **Root Folder:** dropdown com pastas destino (ex: "/movies", "/external/media/movies").
     - Pasta onde os arquivos serão armazenados (ou movidos, se configurado abaixo).

4. Se você **alterou a pasta raiz (Root Folder)** e o filme tem arquivos já baixados:
   - Um **diálogo de confirmação** aparece: "Move Files?"
   - **"Yes":** Solicita ao servidor que mova os arquivos para a nova pasta.
   - **"No":** Apenas atualiza o banco de dados; arquivos permanecem no local antigo.

5. Tocar **"Save"** (ícone de checkmark ou botão no rodapé).
   - Exibe progresso indeterminado do envio da movimentação, com origem e destino. O aviso confirma apenas o aceite da solicitação, não o movimento físico; confirme a conclusão no Radarr.

**Observações:**
- Alterações são aplicadas imediatamente ao Radarr.
- Se houver erro ao salvar, um snackbar exibe a mensagem de erro.
- Você pode voltar sem salvar tocando no ícone de voltar.

## Deletar filme da biblioteca — remover do Radarr

**Onde fica:** Tela de detalhes do filme → menu ⋮ (três pontos) → "Delete".

**Passo a passo:**
1. Abrir detalhes do filme.
2. Tocar no **menu ⋮** (três pontos) no canto superior direito.
3. Selecionar **"Delete"** (texto em vermelho para indicar ação destrutiva).
4. Um **diálogo de confirmação** aparece:
   - Título: "Delete Movie?"
   - **Checkbox** "Delete files from disk" (opcional) — se marcado, também remove os arquivos físicos do servidor.
   - **Checkbox "Add import exclusion list"** (opcional) — se marcado, adiciona o filme à lista de exclusão do Radarr, impedindo que ele seja re-importado automaticamente por listas/import lists no futuro.
   - Botões: "Cancel" e "Delete" (em vermelho).
5. Marcar ou deixar desmarcado os checkboxes conforme desejado.
6. Tocar **"Delete"** para confirmar.
7. Snackbar confirma "Movie deleted successfully" e a tela volta à lista de filmes.

**Observações:**
- O filme é removido do Radarr imediatamente.
- Os arquivos em disco são removidos **somente se** o checkbox "Delete files from disk" estiver marcado.
- **Import exclusion** é útil quando você não quer que o filme volte automaticamente via listas de importação — ele permanece na exclusion list do Radarr até você removê-lo de lá (pela web do Radarr).
- Esta ação é destrutiva e não pode ser desfeita via app (você pode re-adicionar o filme manualmente).

## Purge filme — remover tudo (Radarr + qBittorrent)

**Onde fica:** Tela de detalhes do filme → menu ⋮ (três pontos) → "Purge".

Use o **Purge** quando quiser remover completamente um filme **e** liberar o espaço em disco ocupado pelos torrents fonte no qBittorrent. Diferente de "Delete" (que só remove o filme do Radarr, opcionalmente os arquivos importados), o Purge também deleta os **torrents originais** — inclusive **duplicatas cross-seed** — para que o espaço dos dados em hardlink seja efetivamente reclaimado.

**Passo a passo:**
1. Abrir detalhes do filme.
2. Tocar no **menu ⋮** (três pontos) no canto superior direito.
3. Selecionar **"Purge"** (ícone `delete_forever`, texto vermelho).
4. Um **diálogo de confirmação** aparece:
   - Título: `Purge movie`.
   - Mensagem: `This will permanently remove "[Título do filme]" from Radarr, delete its media files, and delete all source torrents (plus cross-seed duplicates) from qBittorrent. Frees disk space used by hardlinked data.`
   - Botões: "Cancel" e "Purge" (botão vermelho).
5. Tocar **"Purge"** para confirmar.
6. Se algum torrent tiver semeado **menos** que os "Minimum seeding days" configurados, aparece o diálogo **"Torrents still seeding"** listando esses torrents, com as opções "Cancel" (aborta tudo), "Keep seeding" (remove o filme e os arquivos, mas mantém esses torrents) e "Delete all" (apaga tudo). Ver `system.md` → "Proteção de torrents".
7. Um diálogo com o título da operação e barra indeterminada informa que aguarda o servidor; a API não expõe percentual do trabalho interno. Aguarde o resultado.
8. Snackbar confirma `Movie purged.` seguido de um resumo multi-linha:
   - `Queue items: N` — itens removidos da fila do Radarr.
   - `Media files: N` — arquivos de mídia que o filme tinha (contados antes da remoção no Radarr).
   - `Torrents: N (+M cross-seed)` — torrents deletados no qBittorrent (+ duplicatas cross-seed aprovadas).
   - Ou `qBittorrent skipped — configure a qBittorrent instance.` se nenhuma instância do qBittorrent estiver configurada (nesse caso só o lado Radarr é afetado).
9. A central de notificações também recebe registros locais do tipo purge para cada torrent removido.
10. Volta automaticamente à lista de filmes (que é recarregada).

**O que o Purge faz, por trás:**
1. Coleta os hashes dos torrents fonte a partir do histórico (eventos grabbed/imported) e da fila do Radarr.
2. Conta os arquivos de mídia do filme (valor apenas informativo, usado no resumo).
3. Remove o filme do Radarr com `deleteFiles: true` — é o próprio Radarr que apaga os arquivos em disco.
4. **Só depois que essa remoção dá certo**, limpa os itens da fila do Radarr (`removeFromClient: true`).
5. Lista os torrents no qBittorrent e deleta os que batem pelo hash, **mais** candidatos a duplicata cross-seed detectados por **nome normalizado**.
6. Para cada candidato cross-seed, o app abre um diálogo com detalhes (nome, hash, tamanho, save path e tags) e você escolhe **Delete** ou **Keep** individualmente.
7. Deleta os torrents aprovados com `deleteFiles: true`. Com hardlinks, o espaço só é liberado quando **todos** os hardlinks dos mesmos dados são removidos — por isso o Purge atua nos dois lados.

**Observações:**
- **Downloads preservados em caso de falha:** a fila e os torrents só são tocados depois que o filme sai do catálogo do Radarr. Se a remoção falhar, o download em andamento continua intacto.
- **Irreversível:** o filme sai do Radarr e os torrents saem do qBittorrent; re-adicionar exige busca manual.
- **Sem blocklist:** como o filme é removido do catálogo, ele deixa de ser monitorado e não é re-grabbed automaticamente.
- **Aprovação manual por duplicata:** candidatos cross-seed só são deletados quando você aprova no diálogo; os não aprovados permanecem no qBittorrent.
- **Sem instância do qBittorrent:** o Purge só atua no lado Radarr; um aviso é exibido no snackbar.
- Se você usa **múltiplas instâncias** de qBittorrent/Radarr/Sonarr, o Purge usa a primeira instância do qBittorrent configurada — pode não ser a correta.

## Deletar arquivo de mídia de um filme — remover arquivo individual

**Onde fica:** Tela de detalhes do filme → seção "Files & Metadata" → ícone de lixeira ao lado do arquivo.

**Passo a passo:**
1. Abrir detalhes do filme.
2. Scroll para a seção **"Files & Metadata"**.
3. Localizar o arquivo desejado (geralmente há um arquivo principal + extras).
4. Tocar no **ícone de lixeira** (🗑️) ao lado do arquivo.
5. Um **diálogo de confirmação** aparece:
   - Mensagem: "Are you sure you want to delete this file?"
   - Botões: "Cancel" e "Delete".
6. Tocar **"Delete"** para confirmar.
7. Snackbar confirma "File deleted successfully".
8. A tela atualiza e o arquivo desaparece da lista.

**Observações:**
- Remove **apenas o arquivo selecionado** do disco do servidor.
- O filme permanece na biblioteca com status **"Missing"** (em vermelho).
- Você pode re-buscar uma nova release tocando em "Search" na tela de detalhes.

## Buscar release manualmente (interactive search/grab) de um filme

**Onde fica:** Tela de detalhes do filme → botão "Search" ou "Manual Search" (ou "Grab").

**Passo a passo:**
1. Abrir detalhes do filme.
2. Localizar e tocar no botão **"Search"** ou **"Interactive Search"** (geralmente no topo da tela ou como botão flutuante).
3. Um **sheet (ReleasesSheet)** abre com lista de releases disponíveis dos indexadores do Radarr:

**Cada release exibe:**
   - **Título/Nome** da release.
   - **Indexer** (qual site: The Pirate Bay, 1337x, etc).
   - **Score** numérico (calculado automaticamente pelo Radarr baseado no perfil de qualidade; maior = melhor).
   - **Seeders** (quantos peers estão fazendo seed da release).
   - **Idade** (quando foi publicada; ex: "2 days ago").
   - **Tamanho** do arquivo (ex: 2.5 GB).

4. **Opções de ordenação** no topo do sheet:
   - Dropdowns para mudar ordem de exibição (Score, Seeders, Age, Size, Indexer).
   - Botão de toggle para Ascending/Descending.
   - A lista reordena instantaneamente.

5. Tocar na **release desejada**.
6. Um **diálogo de confirmação** aparece:
   - Mensagem: "Are you sure you want to grab [título da release]?"
   - Botões: "Cancel" e "Download".
   - **Release rejeitada:** releases que o Radarr rejeitou (ex: idioma ou qualidade fora do perfil) continuam podendo ser baixadas, pois a escolha é do usuário. O diálogo mostra um **aviso com os motivos da rejeição** e o botão passa a ser **"Download anyway"**. O ícone de download dessas releases fica em vermelho e os motivos também aparecem na tela de detalhes da release.
7. Tocar **"Download"** (ou **"Download anyway"**) para confirmar.
   - Enquanto o envio acontece, o ícone de download **daquela release vira um indicador de progresso** e o botão de download das demais releases fica desabilitado — não é preciso tocar de novo.
   - A release é **enviada ao cliente de download** (configurado no Radarr: qBittorrent, Transmission, etc).
   - Snackbar confirma sucesso. Se falhar, o sheet continua aberto, o ícone volta ao normal e um snackbar de erro explica o motivo.
8. Você pode monitorar o progresso indo para **Atividade → Queue**.

**Observações:**
- A lista de releases vem **em tempo real** dos indexadores configurados no Radarr.
- O score é calculado pelo Radarr com base no seu perfil de qualidade; nem sempre a release com maior score é a melhor (considere seeders e tamanho também).
- Uma vez "grabbed", a release entra na fila de download e geralmente é importada automaticamente quando concluída.
- Se a importação falhar automaticamente, você pode usar **Manual Import** em Atividade → Queue.

The interactive release list shows an indeterminate “Searching indexers for releases” stage. Refresh preserves previous results while waiting; a failed refresh keeps them visible and offers Retry. Download and detail actions resume when fresh results arrive. Playback preparation shows Jellyfin authentication, library matching, scan request/indexing when needed, and session preparation. Closing it cancels opening the player, not an already-requested server scan.
