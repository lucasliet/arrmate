---
name: series
description: Adicionar/detalhes/episódios/editar/deletar série, discover busca por título ID URL TVDB IMDb, deletar arquivo de episódio, deletar todos os arquivos da série ou de uma temporada inteira, purge (remover série + arquivos + torrents no qBittorrent), importar do Jellyfin, import exclusion
---

# Séries

## Adicionar série — buscar e cadastrar no Sonarr

**Location:** **Series** → **"Add series"** in the wide toolbar, or **"+"** in the bottom-right corner on compact layouts. With Jellyfin configured, choose **Search for a series** or **Import from Jellyfin**. Without Jellyfin, both open **Discover** in series mode directly.

> **Shortcut:** Choose **Search for a series** in the add menu when Jellyfin is configured; otherwise the add control opens Discover directly. See the discovery section below for title, ID, or URL search.

**Passo a passo:**
1. Open **Series** in bottom navigation or the sidebar.
2. Select **"Add series"** in the wide toolbar, or the **"+"** floating button on compact layouts. If Jellyfin is configured, choose **Search for a series**.
3. Abre a tela **Discover** com AppBar "Add Series" e ícone **X** ("Close") à direita para sair.
4. No campo **"Search"**, digite o título da série (ex: "Breaking Bad", "Game of Thrones").
5. A busca roda sozinha com debounce enquanto você digita; pressionar Enter dispara a busca imediatamente.
6. **Resultados aparecem com:**
   - Poster thumbnail no lado esquerdo.
   - Título da série.
   - Subtítulo com ano e nota (ex: "2008 · 9.5"), ou "No rating" quando não há nota.
   - Séries que **já estão na biblioteca** mostram um ✅ **check verde** no lugar do chevron; tocar nelas **abre a série na biblioteca** em vez de adicionar.
7. Tocar em um resultado ainda não adicionado.
8. Abre a etapa **"Series Preview"** (AppBar com esse título e seta de voltar): poster grande, "Título (Ano)", linha com certificação · emissora · gêneros, sinopse e botão **"Configure Addition"**.
9. Tocar em **"Configure Addition"** para abrir a etapa final (AppBar com o título da série, seta de voltar e botão **"Add"** à direita):
   - **Monitor:** dropdown com All Episodes, Future Episodes, Missing Episodes, Existing Episodes, Recent Episodes, Pilot Episode, etc.
   - **Monitor New Seasons:** switch — se ON, novas temporadas entram monitoradas.
   - **Series Type:** dropdown com opções:
     - **Standard** (padrão): episódios numerados por temporada e número (S01E01, S01E02).
     - **Anime**: usa numbering absoluto (1, 2, 3...) e geralmente com nomes customizados.
     - **Daily**: episódios numerados por data de exibição (AAAA-MM-DD).
   - **Season Folder:** switch (padrão ON) — se ON, cria pastas por temporada (Season 01, Season 02, etc).
   - **Quality Profile:** dropdown listando perfis do Sonarr.
   - **Root Folder:** dropdown com pastas destino.
   - **Tags:** chips das tags da instância (aparece só quando o Sonarr tem tags cadastradas). A lista é relida do servidor ao abrir o formulário, então uma tag criada depois do teste de conexão também aparece.
10. Tocar **"Add"** no canto superior direito (mostra uma barra indeterminada com o envio da solicitação e, após aceite, a atualização da biblioteca).
11. Snackbar confirma "Series added successfully" e a lista atualiza.

**Observações:**
- O aceite da inclusão no Sonarr não confirma download dos episódios. Se a atualização da biblioteca falhar após o aceite, atualize a lista antes de tentar novamente.
- O tipo de série afeta como o Sonarr renomeia e busca episódios.
- "Season Folder" ON recomendado para organização clara no disco.
- Se faltar quality profile ou root folder, o app avisa "Please select a series, quality profile, and root folder" e não envia.

## Adicionar via Discover — busca por título ID ou URL

**Location:** **Series** → **"Add series"** in the wide toolbar, or **"+"** in the bottom-right corner on compact layouts. With Jellyfin configured, choose **Search for a series** or **Import from Jellyfin**. Without Jellyfin, both open **Discover** in series mode directly.

**Discover** opens in the media type of the originating library. Use **"Add movie"** / **"Add series"** in wide toolbars or **"+"** in compact layouts. Choose the search option when the add menu appears. To change media type, open the other library first. Search accepts titles, identifiers, and URLs.

**Layout da tela:**
- **AppBar** com título "Add Series" e ícone **X** ("Close").
- Campo **"Search"** com exemplos no hint (`Breaking Bad, tvdb:81189, imdb:tt0903747`).
- Dropdown **"Sort"** e chip **"Hide already added"** logo abaixo (empilhados em telas muito estreitas).

**Como buscar:**
- **Por título:** digite o nome (ex: "Severance") — a busca tem debounce e roda automaticamente enquanto você digita.
- **Por ID TVDB/IMDb:** cole o identificador (ex: `tt11280740`, o ID do TVDB).
- **Por URL:** cole um link do IMDb ou TVDB — o app extrai o ID embutido na URL e faz o lookup.

**Resultados:**
- Cada resultado mostra poster, título, ano e nota.
- Resultados que já estão na sua biblioteca aparecem marcados como existentes.
- Use o chip **"Hide already added"** para ocultar itens que você já tem.
- Use o **dropdown "Sort"** para reordenar por relevância, data ou avaliação.

**Adicionar:**
- Toque em um resultado para abrir o "Series Preview" e depois "Configure Addition" (Monitor, Monitor New Seasons, Series Type, Season Folder, Quality Profile, Root Folder, Tags) — mesmas etapas do fluxo padrão.
- Em seguida, toque em **"Add"** no canto superior direito.

**Identificar a série no "Series Preview":**
- Depois da sinopse aparece a seção **"Cast"** (elenco, com foto, nome e personagem), em uma fileira rolável na horizontal.
- O elenco vem do servidor público de metadados do Sonarr (`skyhook.sonarr.tv`), consultado direto pelo app. Ele não informa equipe nem título original, então essas informações só existem para filmes. Sem acesso a ele, a prévia continua funcionando só com pôster, título e sinopse. Na versão web essas seções não aparecem: o navegador não consegue ler esse servidor (sem CORS), então o app nem faz a consulta.

**Tocar em uma pessoa (elenco ou equipe):**
- Funciona na prévia antes de adicionar e na tela de detalhes. Abre uma folha **"In your library"** com os **outros** filmes e séries da sua biblioteca em que a pessoa aparece; o título de origem fica de fora.
- Tocar em um resultado abre os detalhes dele; voltar retorna para onde você estava.
- O Sonarr não informa elenco, então na primeira vez o app consulta série por série no servidor público de metadados, mostrando **"Checking the cast of your series: X of Y"**. A barra usa a quantidade real de séries verificadas sobre o total, incluindo falhas; os resultados aparecem aos poucos e ficam guardados no aparelho por 30 dias. Fechar a folha pausa a consulta; ela continua na próxima abertura.
- Séries são comparadas só pelo nome, então homônimos podem aparecer juntos. Só o elenco conta para séries, não a equipe.
- Na versão web, só filmes são listados.

**Observações:**
- O tipo de mídia do Discover vem do parâmetro `type` do deep link: `arrmate:///discover?type=series` ou `arrmate:///search?q=<termo>&type=series` (sem o parâmetro, o padrão é filme).
- A extração de ID funciona para os formatos de URL mais comuns do IMDb e TVDB.

## Importar do Jellyfin — séries que faltam no Sonarr

**Onde fica:** Configurações → seção "System" → "System Management" → seção "Server" → **"Import from Jellyfin"**, ou na aba **Séries** → botão **+ / Add series** → **Import from Jellyfin** (aparece quando há uma instância Jellyfin).

1. A aba **Series** lê a biblioteca do Jellyfin aos poucos e lista só o que ainda não está no Sonarr.
2. Escolher **Quality Profile** e **Root Folder**, marcar os itens (ou **"Select all"**) e tocar em **"Import N items"**.
3. No fim aparece o resumo. **"Retry failed items"** reenvia só os que falharam, com as mesmas opções. **"Done"** retorna à biblioteca de séries com os itens atualizados.

**Observações:**
- A importação usa o ID externo (TVDB, IMDb ou TMDB), sem busca por título. Itens sem ID compatível ficam em **"items left out"**, com o motivo.
- Os itens entram **sem monitoramento**. **"Monitor imported items"** vem sempre desligado, mesmo que a última adição manual tenha sido monitorada. Ligar monitora todos os episódios e as novas temporadas, menos os especiais. Com ele ligado, o Sonarr pode baixar o item quando surgir um lançamento.
- A importação associa os arquivos físicos existentes sem mover, copiar ou baixar nada. O aplicativo verifica os caminhos automaticamente. Se montagens diferentes impedirem a correspondência, use o remapeamento opcional de raízes, com origem Jellyfin e destino Radarr/Sonarr claramente identificados. A raiz do Jellyfin é sugerida apenas quando a configuração da biblioteca permite verificá-la sem ambiguidade; caso contrário, informe o prefixo da biblioteca, não o caminho de um título. O mapeamento salvo é editável por par de servidores e raiz de destino. O aplicativo verifica os arquivos visíveis e os registros após a varredura; caminhos ambíguos, conflitos ou arquivos não reconhecidos são falhas, não sucessos. Títulos que já existem no catálogo são excluídos, mesmo sem arquivos. Uma tentativa interrompida pode repetir a verificação apenas dos títulos confirmadamente adicionados na mesma execução. Pastas com vídeos extras ou caminhos inválidos, raízes do sistema de arquivos e filmes ou episódios com múltiplas versões de arquivo são recusados antes de cadastrar o título.
- Uma série que o Jellyfin lista sem nenhum arquivo de episódio (por exemplo, com a pasta vazia) falha com **"Jellyfin has no episode files for this series"**. O remapeamento de raízes não resolve: coloque os episódios na pasta, atualize a biblioteca no Jellyfin e tente de novo.
- Se a pasta já pertence a outro título no Sonarr, o item falha com **"This folder already belongs to …"** e nada é duplicado nem alterado. Em geral o Sonarr baixou o arquivo errado ou o Jellyfin identificou o título errado: confira os dois e corrija a origem antes de tentar de novo.
- A data de adição de novos títulos é a do momento da importação, não a do Jellyfin.
- Sair da tela durante a importação não interrompe o envio; o resumo continua lá na volta. Sair após concluir o envio fecha o resumo, e reabrir a tela consulta a biblioteca de novo.
- Se não houver pasta raiz ou perfil de qualidade, configure a opção no servidor e toque em Retry; a importação fica desativada até que ambas estejam disponíveis.

## Detalhes da série — temporadas episódios histórico

**Onde fica:** Aba Séries → tocar em qualquer série (no grid ou na lista).

Ao tocar em uma série, abre a tela **SeriesDetailsScreen** com layout em scroll vertical:

**AppBar (topo expansível):**
- **Fanart** (imagem de fundo grande) que encolhe conforme scroll.
- **Ícone de voltar** (seta) no canto superior esquerdo.
- **4 ícones de ação** no canto superior direito (da esquerda para direita):
  1. **Refresh & Scan** (ícone `manage_search`) — tooltip "Refresh & Scan" — dispara rescan de arquivos no Sonarr.
  2. **Automatic Search** (ícone `travel_explore`) — tooltip "Automatic Search" — dispara busca automática de releases.
  3. **Monitor Toggle** (ícone `bookmark` preenchido / `bookmark_border`) — tooltip "Monitor" ou "Unmonitor" — alterna monitoramento da série.
  4. **Menu** (ícone ⋮ PopupMenuButton) — opções:
     - **"Edit"** → abre SeriesEditScreen.
     - **"Delete files"** (ícone `delete_sweep`) → apaga todos os arquivos da série em disco, mas mantém a série cadastrada no Sonarr. Fica **desabilitado** (acinzentado) quando a série não tem nenhum arquivo baixado.
     - **"Delete"** (texto vermelho) → abre diálogo de confirmação com checkbox **"Also delete files from disk"** (apagar também arquivos do disco) e botões "Cancel" e "Delete" (vermelho).
     - **"Purge"** (ícone `delete_forever`, texto vermelho) → remove tudo (catálogo + arquivos + torrents fonte no qBittorrent, incluindo duplicatas cross-seed) para liberar o espaço em disco usado por dados com hardlink. Ver seção "Purge série — remover tudo (Sonarr + qBittorrent)".
- Título da série fica visível no topo conforme scroll.

**Poster e informações principais:**
- **Poster** no lado esquerdo. Toque abre o poster em tela cheia: pinça, roda do mouse para cima ou scroll do trackpad aumentam o zoom até 4×; rolar para baixo no mínimo (1×) não reduz. Fechar volta aos detalhes.
- **Título** em bold.
- **Ano** de início.
- **Nota/Rating** (ex: 9.5/10).
- **Gêneros** (tags coloridas: "Drama", "Crime", etc).
- **Status** (ex: "Continuing" ou "Ended").
- **Network** (canal: "AMC", "HBO", etc).
- **Próxima exibição** (se série está em produção: data e hora do próximo episódio).
- **Badges de status** (coloridos):
  - Indicadores de quantos episódios estão baixados vs. faltando.

**Seções abaixo (scroll):**

**1. Overview:**
- Sinopse/resumo da série.
- Contagem de temporadas e episódios totais.
- Status (Continuing/Ended).
- Links externos (IMDb, TVDb, TheMovieDb).

**Cast:**
- Depois das informações da série aparece **"Cast"** (elenco), em uma fileira rolável na horizontal. Vem do servidor público de metadados do Sonarr, por isso não aparece na versão web.
- Toque em uma pessoa para ver outros títulos dela na sua biblioteca (ver "Tocar em uma pessoa").

**2. Seasons:**
- **Botões no topo** (texto pequeno, não FAB):
  - **"All"**: monitora todas as temporadas de uma vez.
  - **"None"**: remove monitoramento de todas as temporadas de uma vez.
- Lista de **todas as temporadas** em cards/tiles:
  - Cada temporada mostra:
    - **Número** (ex: "Season 1", "Season 2").
    - **Contagem de episódios** (ex: "10 episodes").
    - **Indicador circular de progresso** mostrando quantos episódios estão baixados vs. total.
    - **Botão de ícone** (bookmark) ao lado — toque para monitorar/desmonitorar aquela temporada individualmente.
  - Toque em uma temporada para **abrir a tela completa SeasonDetailsScreen** (tela cheia com seta de voltar para retornar aos detalhes da série).

**3. Torrents:**
- Só aparece quando há uma instância qBittorrent configurada.
- Lista os torrents do cliente que sustentam a série, resolvidos pelo histórico da própria série (eventos **Grabbed** e **Imported**) e pela fila do Sonarr, casados com os infohashes do qBittorrent — season packs incluídos. É a mesma resolução usada pelo Purge, então a lista mostra exatamente o que um Purge da série apagaria.
- Inclui as cópias **cross-seed** do mesmo release (mesmo nome, infohash diferente), marcadas com o badge "Cross-seed".
- Tocar em um card abre a ficha de detalhes do torrent (pausar, retomar, rechecar, arquivos, peers). O botão "Open in library" não aparece — você já está na tela da série.
- Se nada for encontrado: "No torrents in the download client".

**Arquivos e histórico:** diferente de Filmes, a tela da série **não** tem seções "Files & Metadata" nem "History" no nível da série. Os arquivos e o histórico ficam por episódio: Seasons → temporada → tocar no episódio abre a ficha com o arquivo, os torrents e o histórico daquele episódio.

**Botões de ação (AppBar — 4 ícones no canto superior direito):**
1. **Refresh & Scan** (ícone `manage_search`): dispara rescan de arquivos no Sonarr.
2. **Automatic Search** (ícone `travel_explore`): dispara busca automática de releases no Sonarr.
3. **Monitor Toggle** (ícone `bookmark`/`bookmark_border`): alterna monitoramento da série (ON ↔ OFF).
4. **Menu ⋮** (PopupMenuButton):
   - **"Edit"**: abre SeriesEditScreen.
   - **"Delete files"**: apaga todos os arquivos da série em disco (série continua no Sonarr). Desabilitado quando não há arquivos.
   - **"Delete"**: remove a série da biblioteca (diálogo de confirmação com opção de apagar arquivos do disco).
   - **"Purge"** (vermelho): remove catálogo + arquivos + torrents fonte no qBittorrent (incl. cross-seed). Libera espaço de dados com hardlink.

**Observações:**
- Tocar em uma temporada abre a tela **SeasonDetailsScreen** (tela cheia) com a lista de episódios. Use a seta de voltar para retornar aos detalhes da série.
- Você pode monitorar/desmonitorar temporadas individuais sem deletá-las.

## Episódios e temporadas — monitorar e buscar release

**Onde fica:** Detalhes da série → seção "Seasons" → tocar em uma temporada.

**Passo a passo:**
1. Abrir detalhes da série (tocando na série na lista).
2. Scroll para a seção **"Seasons"**.
3. Tocar em uma temporada (ex: "Season 1").
4. A tela **SeasonDetailsScreen** abre em tela cheia exibindo lista de episódios (use a seta de voltar para retornar aos detalhes da série).

**AppBar da SeasonDetailsScreen:**
- **Título**: "[Nome da série] - Season [N]".
- **Botão "Automatic Search"** (ícone `travel_explore` no canto superior direito): dispara busca automática de releases para toda a temporada.
- **Botão "Interactive Search"** (ícone `troubleshoot` no canto superior direito): abre a busca manual de releases da temporada (lista de releases com ordenação e ação de download). Releases rejeitadas pelo Sonarr também podem ser baixadas: o diálogo de confirmação lista os motivos da rejeição como aviso e o botão vira **"Download anyway"**.
- **Botão "Delete season files"** (ícone `delete_sweep` no canto superior direito): apaga todos os arquivos dessa temporada em disco. **Desabilitado** (acinzentado) quando a temporada não tem nenhum episódio com arquivo baixado.
- **Botão "Purge season"** (ícone `delete_forever` no canto superior direito): remove episódios e arquivos da temporada no Sonarr e também remove torrents fonte no qBittorrent (com aprovação individual de cross-seed).

**Cada episódio exibe:**
   - **Número do episódio** (ex: "S01E01", "S01E02").
   - **Título** do episódio em bold.
   - **Data de exibição** (ex: "May 20, 2008").
   - **Ícone/Badge de status:**
     - 🟢 Verde = baixado/importado.
     - 🔴 Vermelho = monitorado mas faltando.
     - ⚫ Cinza = não monitorado.
     - 🔵 Azul = próximo a exibir.
   - **Ações do episódio** (à direita). No **celular** (tela estreita) ficam num **menu ⋮ "Episode actions"**; em **tablet, web e desktop** (tela larga) aparecem como botões de ícone lado a lado. As ações são: **Watch in Jellyfin** (só aparece quando o episódio tem arquivo e há uma instância Jellyfin), **Monitor episode / Unmonitor episode**, **Automatic Search** e **Interactive Search**.

5. **Opções da temporada e por episódio:**
   - Tocar em **Automatic Search** na AppBar para buscar releases da temporada inteira.
   - Tocar em **Interactive Search** na AppBar para abrir o sheet de releases da temporada com ordenação por score/seeders/idade/tamanho/indexador.
   - No celular, abrir o menu ⋮ do episódio (em tela larga, usar os botões de ícone) e tocar em **Monitor episode** / **Unmonitor episode** para monitorar ou desmonitorar um episódio individual.
   - No celular, abrir o menu ⋮ do episódio (em tela larga, usar os botões de ícone) e tocar em **Automatic Search** ou **Interactive Search** para buscar releases daquele episódio (a busca interativa abre o sheet de releases).
   - Tocar em qualquer lugar do tile para ver **detalhes completos do episódio** (nome, sinopse, elenco, etc). A ficha do episódio traz, entre o arquivo e o histórico, uma seção **Torrents** com os torrents do cliente que sustentam aquele episódio — um season pack aparece em todos os episódios que ele cobre, e cópias cross-seed vêm marcadas com o badge "Cross-seed". Tocar em um card abre a ficha do torrent.

6. Se tocou em uma release na busca:
   - Diálogo: "Are you sure you want to grab [título da release]?"
   - Tocar "Download" para confirmar.
   - Enquanto o envio acontece, o ícone de download daquela release vira um indicador de progresso e as demais ficam desabilitadas.
   - A release é enviada ao cliente de download.
   - Monitore em Atividade → Queue.

**Observações:**
- A busca de release por episódio funciona **exatamente igual** à de Filmes.
- Você pode monitorar/desmonitorar episódios individuais ou em massa (via temporada).
- Status de episódio reflete o estado no Sonarr em tempo real.

## Editar série — tipo monitoramento qualidade pasta raiz pasta de temporada

**Onde fica:** Tela de detalhes da série → botão "Edit" ou menu ⋮ → "Edit".

**Passo a passo:**
1. Abrir detalhes da série.
2. Tocar em **"Edit"** (ícone de lápis) ou acessar via menu ⋮.
3. Abre a tela **SeriesEditScreen** com campos editáveis:

**Campos disponíveis:**
   - **Monitored:** toggle ON/OFF.
     - ON: o Sonarr busca episódios ativamente.
     - OFF: o Sonarr ignora a série.
   - **Series Type:** dropdown com opções (Standard, Anime, Daily).
     - Afeta renomeação e numbering de episódios no disco.
     - **Standard:** S##E## (ex: S01E05).
     - **Anime:** numbering absoluto + nomes customizados.
     - **Daily:** data de exibição (ex: 2008-05-20).
   - **Quality Profile:** dropdown com perfis do Sonarr.
     - Define qualidade para futuras buscas de episódios.
   - **Root Folder:** dropdown com pastas destino.
     - Pasta raiz onde a série será armazenada (ou movida).
   - **Season Folder:** toggle ON/OFF.
     - ON: cria pastas por temporada (Season 01, Season 02).
     - OFF: todos episódios na pasta raiz da série.

4. Se você **alterou Root Folder** e há episódios já baixados:
   - Um **diálogo de confirmação** aparece: "Move Files?"
   - **"Yes":** Solicita ao servidor que mova os arquivos.
   - **"No":** Apenas atualiza banco de dados.

5. Tocar **"Save"** (ícone de checkmark ou botão no rodapé).
   - Exibe progresso indeterminado do envio da movimentação, com origem e destino. O aviso confirma apenas o aceite da solicitação, não o movimento físico; confirme a conclusão no Sonarr.

**Observações:**
- Tipo de série é importante: mudar de Standard para Anime afeta toda a estrutura de nomeação.
- Season Folder ON recomendado para organização clara.

## Deletar série da biblioteca — remover do Sonarr

**Onde fica:** Tela de detalhes da série → menu ⋮ (três pontos) → "Delete".

**Passo a passo:**
1. Abrir detalhes da série.
2. Tocar no **menu ⋮** (três pontos) no canto superior direito.
3. Selecionar **"Delete"** (texto em vermelho).
4. Um **diálogo de confirmação** aparece:
   - Mensagem: `Are you sure you want to delete "[Título da série]"?`
   - **Checkbox "Also delete files from disk"** (apagar também arquivos do disco) — desmarcado por padrão.
   - **Checkbox "Add import exclusion list"** (opcional) — se marcado, adiciona a série à lista de exclusão do Sonarr (`addImportListExclusion`), impedindo que ela seja re-importada automaticamente por listas/import lists no futuro.
   - Botões: "Cancel" e "Delete" (botão vermelho).
5. Marcar as checkboxes **se também quiser apagar os arquivos** em disco e/ou adicionar a exclusão.
6. Tocar **"Delete"** para confirmar.
7. Snackbar confirma:
   - "Series deleted" (se checkbox desmarcado), ou
   - "Series and files deleted" (se checkbox marcado).
8. Volta automaticamente à lista de séries.

**Observações:**
- A série é removida do Sonarr imediatamente.
- Arquivos em disco só são apagados se a checkbox estiver marcada.
- **Import exclusion** é útil quando você não quer que a série volte automaticamente via listas de importação — ela permanece na exclusion list do Sonarr até você removê-la de lá (pela web do Sonarr).
- Não pode ser desfeito via app (re-adicionar manualmente se necessário).

## Purge série — remover tudo (Sonarr + qBittorrent)

**Onde fica:** Tela de detalhes da série → menu ⋮ (três pontos) → "Purge".

Use o **Purge** quando quiser remover completamente uma série **e** liberar o espaço em disco ocupado pelos torrents fonte no qBittorrent. Diferente de "Delete" (que só remove a série do Sonarr, opcionalmente os arquivos importados), o Purge também deleta os **torrents originais** — inclusive **duplicatas cross-seed** — para que o espaço dos dados em hardlink seja efetivamente reclaimado.

**Passo a passo:**
1. Abrir detalhes da série.
2. Tocar no **menu ⋮** (três pontos) no canto superior direito.
3. Selecionar **"Purge"** (ícone `delete_forever`, texto vermelho).
4. Um **diálogo de confirmação** aparece:
   - Título: `Purge series`.
   - Mensagem: `This will permanently remove "[Título da série]" and all its episodes from Sonarr, delete its media files, and delete all source torrents (plus cross-seed duplicates) from qBittorrent. Frees disk space used by hardlinked data.`
   - Botões: "Cancel" e "Purge" (botão vermelho).
5. Tocar **"Purge"** para confirmar.
6. Se algum torrent tiver semeado **menos** que os "Minimum seeding days" configurados, aparece o diálogo **"Torrents still seeding"** listando esses torrents, com as opções "Cancel" (aborta tudo), "Keep seeding" (remove a série e os arquivos, mas mantém esses torrents) e "Delete all" (apaga tudo). Ver `system.md` → "Proteção de torrents".
7. Um diálogo com o título da operação e barra indeterminada informa que aguarda o servidor; a API não expõe percentual do trabalho interno. Aguarde o resultado.
8. Snackbar confirma `Series purged.` seguido de um resumo multi-linha:
   - `Queue items: N` — itens removidos da fila do Sonarr.
   - `Media files: N` — arquivos de mídia que a série tinha (contados antes da remoção no Sonarr).
   - `Torrents: N (+M cross-seed)` — torrents deletados no qBittorrent (+ duplicatas cross-seed aprovadas).
   - Ou `qBittorrent skipped — configure a qBittorrent instance.` se nenhuma instância do qBittorrent estiver configurada (nesse caso só o lado Sonarr é afetado).
9. A central de notificações também recebe registros locais do tipo purge para cada torrent removido.
10. Volta automaticamente à lista de séries (que é recarregada).

**O que o Purge faz, por trás:**
1. Coleta os hashes dos torrents fonte a partir do histórico (eventos grabbed/imported) e da fila do Sonarr.
2. Conta os arquivos de mídia da série (valor apenas informativo, usado no resumo).
3. Remove a série do Sonarr com `deleteFiles: true` — é o próprio Sonarr que apaga os arquivos em disco.
4. **Só depois que essa remoção dá certo**, limpa os itens da fila do Sonarr (`removeFromClient: true`).
5. Lista os torrents no qBittorrent e deleta os que batem pelo hash, **mais** candidatos a duplicata cross-seed detectados por **nome normalizado**.
6. Para cada candidato cross-seed, o app abre um diálogo com detalhes (nome, hash, tamanho, save path e tags) e você escolhe **Delete** ou **Keep** individualmente.
7. Deleta os torrents aprovados com `deleteFiles: true`. Com hardlinks, o espaço só é liberado quando **todos** os hardlinks dos mesmos dados são removidos — por isso o Purge atua nos dois lados.

**Observações:**
- **Downloads preservados em caso de falha:** a fila e os torrents só são tocados depois que a série sai do catálogo do Sonarr. Se a remoção falhar, o download em andamento continua intacto.
- **Irreversível:** a série sai do Sonarr e os torrents saem do qBittorrent; re-adicionar exige busca manual.
- **Sem blocklist:** como a série é removida do catálogo, ela deixa de ser monitorada e não é re-grabbed automaticamente.
- **Aprovação manual por duplicata:** candidatos cross-seed só são deletados quando você aprova no diálogo; os não aprovados permanecem no qBittorrent.
- **Sem instância do qBittorrent:** o Purge só atua no lado Sonarr; um aviso é exibido no snackbar.
- Se você usa **múltiplas instâncias** de qBittorrent/Radarr/Sonarr, o Purge usa a primeira instância do qBittorrent configurada — pode não ser a correta.

## Deletar todos os arquivos da série — manter série no Sonarr

**Onde fica:** Tela de detalhes da série → menu ⋮ (três pontos) → "Delete files".

Use esta opção quando quiser **liberar espaço em disco** mas continuar acompanhando a série no Sonarr (ex.: para baixar novamente em qualidade diferente, ou aguardar nova temporada).

**Passo a passo:**
1. Abrir detalhes da série.
2. Tocar no **menu ⋮** (três pontos) no canto superior direito.
3. Selecionar **"Delete files"** (ícone `delete_sweep`).
   - Se a opção estiver **acinzentada/desabilitada**, é porque a série não tem nenhum arquivo baixado.
4. Um **diálogo de confirmação** aparece:
   - Mensagem: `Delete all files for "[Título da série]"? This removes every episode file from disk; the series stays in Sonarr.`
   - Botões: "Cancel" e "Delete" (botão vermelho).
5. Tocar **"Delete"** para confirmar.
6. Um diálogo com barra indeterminada informa que aguarda a exclusão no servidor; a API não fornece progresso por arquivo.
7. Snackbar confirma:
   - `Deleted N file(s)` (com a contagem real de arquivos apagados), ou
   - `No files to delete` (se não havia arquivos).

**Observações:**
- A série **permanece** cadastrada no Sonarr — apenas os arquivos físicos são removidos.
- Todos os episódios passam para status "Missing" (vermelho).
- Se a série estiver monitorada, o Sonarr voltará a buscar releases automaticamente.
- A remoção é feita em **uma única chamada em lote** ao Sonarr (endpoint bulk de episode files), então costuma ser rápida mesmo em séries grandes.

## Purge de temporada — remover temporada + arquivos + torrents fonte

**Onde fica:** SeasonDetailsScreen → botão "Purge season" (ícone `delete_forever` na AppBar).

Use esta opção quando quiser remover completamente uma temporada específica, incluindo episódios no Sonarr, arquivos em disco e torrents fonte no qBittorrent.

**Passo a passo:**
1. Abrir detalhes da série.
2. Scroll para **"Seasons"** e tocar na temporada desejada.
3. Na AppBar da SeasonDetailsScreen, tocar no ícone **"Purge season"** (`delete_forever`).
4. Um **diálogo de confirmação** aparece explicando que a operação remove episódios/arquivos da temporada e torrents fonte no qBittorrent.
5. Tocar **"Purge"** para confirmar.
6. Se algum torrent tiver semeado menos que os "Minimum seeding days", aparece o diálogo **"Torrents still seeding"** com as opções "Cancel", "Keep seeding" e "Delete all".
7. Se algum torrent da temporada for um **pack de várias temporadas** (ex.: série completa ou S01-S03), aparece o diálogo **"Multi-season pack found"** para cada um, com os detalhes do torrent e as opções **Keep torrent**/**Delete torrent**. Apagar o pack remove também o download das outras temporadas; os não aprovados continuam no qBittorrent.
8. Se houver candidatos cross-seed, o app abre uma sequência de diálogos para aprovação individual (**Delete**/**Keep**) de cada duplicata. Cópias cross-seed de um pack que você manteve não são perguntadas e também ficam, porque costumam compartilhar os mesmos dados em disco.
9. Um diálogo com barra indeterminada informa que aguarda o servidor enquanto o purge é executado.
10. Snackbar confirma o purge com resumo da quantidade de arquivos e de torrents removidos (as cópias cross-seed aprovadas entram na conta). Em seguida a série, as temporadas e a lista de torrents são recarregadas.

**Observações:**
- A operação atua apenas na temporada selecionada; o restante da série permanece no Sonarr.
- No purge de várias temporadas selecionadas de uma vez (seleção por toque longo na lista de temporadas), um pack que cobre só temporadas selecionadas é apagado sem perguntar; a pergunta só aparece quando o pack também contém temporadas fora da seleção.
- Excluir arquivos, pesquisar e fazer purge de temporadas selecionadas mostram o progresso por temporada e um resumo final com falhas e itens não processados. A busca indica apenas o envio dos comandos, não o progresso de downloads. Se houver falha nessas operações de temporada, verifique o servidor antes de iniciar outra ação: não há retry automático ou por item quando o estado do comando não pode ser comprovado.
- A central de notificações recebe registros locais do tipo purge para cada torrent removido.
- Se não houver instância qBittorrent configurada, somente o lado Sonarr é afetado e um aviso é exibido.

## Deletar arquivos de uma temporada inteira

**Onde fica:** SeasonDetailsScreen → botão "Delete season files" (ícone `delete_sweep` na AppBar).

Use esta opção quando quiser **apagar todos os arquivos de uma temporada específica** sem afetar as demais.

**Passo a passo:**
1. Abrir detalhes da série.
2. Scroll para **"Seasons"** e tocar na temporada desejada.
3. Na AppBar da SeasonDetailsScreen, tocar no ícone **"Delete season files"** (`delete_sweep`).
   - Se o ícone estiver **acinzentado/desabilitado**, é porque a temporada não tem nenhum episódio com arquivo.
4. Um **diálogo de confirmação** aparece:
   - Mensagem: `Delete all files for "[Título da série] - Season [N]"? This removes every episode file in this season from disk.`
   - Botões: "Cancel" e "Delete" (botão vermelho).
5. Tocar **"Delete"** para confirmar.
6. Um diálogo com barra indeterminada informa que aguarda a exclusão no servidor.
7. Snackbar confirma `Deleted N file(s)`.

**Observações:**
- Apenas arquivos da temporada selecionada são afetados — outras temporadas permanecem intactas.
- Funciona corretamente com **arquivos multi-episódio** (um arquivo que cobre vários episódios é contado e apagado uma única vez).
- Episódios apagados ficam com status "Missing" e podem ser re-baixados normalmente.

## Deletar arquivo de mídia de episódio — remover arquivo individual

**Onde fica:** Detalhes da série → temporada → episódio → ícone de lixeira.

**Passo a passo:**
1. Abrir detalhes da série.
2. Scroll para **"Seasons"**.
3. Tocar em uma temporada.
4. Na lista de episódios, tocar no episódio que possui arquivo (status verde = "Downloaded").
5. Um **sheet de detalhes do episódio** abre mostrando:
   - Título, número, sinopse.
   - Arquivo(s) associado(s) com codec, resolução, tamanho.
6. Tocar no **ícone de lixeira** (🗑️) ao lado do arquivo.
7. Um **diálogo de confirmação** aparece.
8. Tocar **"Delete"** para confirmar.
9. Snackbar confirma "File deleted successfully".
10. O episódio agora mostra status **"Missing"** (vermelho).

**Observações:**
- Remove **apenas o arquivo selecionado**.
- O episódio permanece na biblioteca com status "Missing".
- Você pode re-buscar uma release pelo menu ⋮ do episódio (celular) ou pelos botões de busca do episódio (tela larga) → **Automatic Search** ou **Interactive Search**.

Interactive release searches for episodes and seasons show the indexer waiting stage, keep previous results on refresh, and offer Retry on failure. Download and detail actions resume when fresh results arrive. Preparing playback shows authentication, library matching, scan/indexing if needed, and session preparation; cancel prevents opening the player, not a server scan already requested.
