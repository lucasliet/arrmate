---
name: library
description: Filtrar/ordenar filmes e séries, alternar grade/lista, busca local
---

# Biblioteca

## Filtrar e ordenar a lista de filmes

**Onde fica:** Aba Filmes → AppBar no topo.

**Passo a passo:**
1. Open **Movies** in bottom navigation or the sidebar.
2. No topo da tela, localize a AppBar com três ícones no canto direito:
   - Ícone de lupa (busca)
   - Ícone de ordenação/filtro (funzinho)
   - Ícone de grid/list (alternância de visualização)
3. Tocar no **ícone de ordenação/filtro** (segundo ícone da direita).
4. Um sheet (painel deslizável) abre com três seções:

**Seção "SORT BY":**
- Opções: Title, Year, Added, Rating, Size, Runtime.
- Selecione uma tocando no radio button ao lado.
- A lista atualiza imediatamente e o sheet fecha.

**Seção "ORDER":**
- Opções: Ascending (A→Z) ou Descending (Z→A).
- Selecione tocando no radio button.
- A lista reflete a mudança instantaneamente.

**Seção "FILTER":**
- Chips (pequenos botões) com opções:
  - **All Movies:** mostra todos os filmes.
  - **Monitored:** apenas filmes com monitoramento ativo.
  - **Unmonitored:** apenas filmes sem monitoramento.
  - **Missing:** filmes monitorados mas sem arquivo baixado.
  - **Downloaded:** filmes com arquivo completamente baixado.
- Toque em um chip para aplicar filtro; o chip muda de cor para indicar seleção.
- A lista atualiza instantaneamente.

**Observações:**
- Você pode combinar sort + filter (ex: ordenar por Rating descendente + mostrar apenas Downloaded).
- Pull-to-refresh (arrastar para baixo) limpa a busca e recarrega.
- A barra de seleção em lote permite ações rápidas para múltiplos itens (Monitor, Unmonitor e opções de Delete via submenu). Cancelar a confirmação de uma ação em lote (ou o aviso de torrents ainda em seed do Purge) mantém a seleção; ela só é limpa quando a ação termina.
- Durante operações em lote, o diálogo mostra o título de cada item, os estados pendente/em processamento/concluído/com falha e a barra de progresso baseada nos itens realmente processados. No fim, confira os resultados. **Retry failed items** tenta só os itens com falha e ainda pendentes no servidor original quando o estado permite uma nova tentativa. Excluir cadastro sem arquivos/exclusões de importação e excluir arquivos remanescentes exige nova confirmação. Purge ou efeitos incertos exigem verificação manual; itens já concluídos e não tentados não são reenviados. Itens não processados após uma falha não são contabilizados como sucesso e continuam visíveis no resumo após a tentativa. Ao fechar, apenas eles ficam selecionados se o servidor original permanece o mesmo. A troca entre as URLs principal e alternativa configuradas para a mesma instância não interrompe o lote; uma mudança de instância, URLs configuradas ou credenciais bloqueia a escrita.

## Filtrar e ordenar a lista de séries

**Onde fica:** Aba Séries → AppBar no topo.

**Passo a passo:**
Funciona exatamente como Filmes:

1. Open **Series** in bottom navigation or the sidebar.
2. Tocar no **ícone de ordenação/filtro**.
3. O sheet exibe as mesmas três seções:

**Seção "SORT BY":**
- Opções: Title, Year, Added, Rating, Size.
- **Nota:** Séries não têm opção "Runtime"; têm "Size" em vez disso.

**Seção "ORDER":**
- Ascending ou Descending (igual a Filmes).

**Seção "FILTER":**
- Chips com opções:
  - **All Series:** todos os títulos.
  - **Monitored:** apenas monitoradas.
  - **Unmonitored:** apenas sem monitoramento.
  - **Ended:** séries finalizadas (status ended).
  - **Continuing:** séries em produção (status continuing).
- **Nota:** Séries usam status de série (Ended/Continuing) em vez de arquivos individuais.

**Observações:** O filtro de séries é pensado em termos de séries inteiras, não episódios individuais. A seleção em lote também suporta ações de Monitor/Unmonitor e submenu de Delete para múltiplas séries.

## Alternar entre visualização em grade e lista

**Onde fica:** Aba Filmes ou Séries → AppBar no topo (terceiro ícone da direita).

**Passo a passo:**
1. Na AppBar, identifique os três ícones do lado direito.
2. Tocar no **terceiro ícone da direita** (grid/list toggle):
   - Se estiver em **grade (grid):** ícone mostra um grid. Ao tocar, muda para mode lista.
   - Se estiver em **lista (list):** ícone mostra linhas. Ao tocar, muda para grid.

**Modo Grade (Grid):**
- Exibe posters em colunas (geralmente 2-3 por linha, dependendo do tamanho da tela).
- Cada poster mostra título e badges de status (ex: "Downloaded", "Missing", "Unmonitored") por cima.
- Toque no poster para abrir detalhes.

**Modo Lista (List):**
- Exibe linhas/tiles horizontais.
- Cada tile mostra:
  - Poster pequeno no lado esquerdo (thumbnail).
  - Título em bold no topo.
  - Metadados abaixo (ano, status, contagem de arquivos, etc).
- Toque no tile para abrir detalhes.

**Observações:** A escolha é salva localmente entre sessões. Você volta a encontrar a mesma visualização na próxima vez que abrir o app.

**Estado vazio:**
- Filmes: "No movies found — Add movies to your Radarr library to see them here".
- Séries: "No series found — Add series to your Sonarr library to see them here".
- Com busca ou filtro ativo: "No results found — Try clearing or adjusting your search query or filters".
- **Exceção durante o tour inicial:** se o tour estiver rodando e não houver Radarr (filmes) ou Sonarr (séries) configurado, a biblioteca mostra **cards de exemplo** sob o aviso "Sample content shown during the tour". Eles não abrem detalhes, não são itens reais e somem assim que o tour é concluído ou pulado, voltando ao estado vazio acima.

## Buscar filme ou série na biblioteca local

**Onde fica:** Aba Filmes ou Séries → AppBar no topo (primeiro ícone da direita).

**Passo a passo:**
1. Na AppBar, toque no **primeiro ícone da direita** (lupa/busca).
2. A AppBar transforma-se em um campo de texto com placeholder:
   - Filmes: "Search movies..."
   - Séries: "Search series..."
3. Comece a digitar o título, ator, gênero ou qualquer texto relevante.
4. **Filtragem em tempo real:** conforme você digita, a lista abaixo atualiza instantaneamente, mostrando apenas títulos que correspondem ao texto.
5. Para limpar a busca:
   - Toque no **ícone X** que aparece no lado direito do campo de busca.
   - Ou toque no **ícone de voltar** (seta) no lado esquerdo para sair do modo busca.

**Comportamento:**
- Busca procura em nome do título, ano, gêneros, nomes de atores (se disponíveis localmente).
- A busca é **case-insensitive** (maiúsculas/minúsculas não importam).
- A busca funciona apenas na **biblioteca local já carregada na memória do app**.

**Observações:**
- **Library search and adding media:** Library search filters items already in your collection. To add new media, select **"Add movie"** / **"Add series"** in the wide toolbar, or **"+"** in compact Movies/Series layouts. If Jellyfin is configured, select the search or Import from Jellyfin option; without Jellyfin, search opens directly.
- **Sem conexão:** Se o app não consegue conectar ao Radarr/Sonarr, a busca continua funcionando nos dados já carregados.
- **Combinação com filtros:** Você pode buscar e depois aplicar filtros/ordenação no mesmo sheet de sort/filter.
