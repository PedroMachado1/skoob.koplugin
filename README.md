# Skoob for KOReader (`skoob.koplugin`)

![Platform](https://img.shields.io/badge/platform-KOReader-green.svg)
![License](https://img.shields.io/badge/license-MIT-blue.svg)
![Version](https://img.shields.io/badge/version-2.6.0-black.svg)

> **Disclaimer / Aviso:** Unofficial community plugin. Not affiliated with, endorsed by, or sponsored by Skoob.
> Plugin comunitário não oficial. Sem vínculo, endosso ou patrocínio do Skoob.

---

## English

A minimal, high-contrast **KOReader** plugin to sync reading progress, bookshelf status, ratings, comments, reading stats/streaks, and track your **Annual Reading Goal** on **Skoob** — with full offline queue support.

### Screenshots

| Reader Popup | Bookshelf (Want to Read) | Bookshelf (Reading) |
| :---: | :---: | :---: |
| ![Reader Popup](assets/screenshots/reader-popup.jpg) | ![Bookshelf - Want to Read](assets/screenshots/shelf-want-to-read.jpg) | ![Bookshelf - Reading](assets/screenshots/shelf-reading.jpg) |

| Book Details | Profile & Annual Goal | Offline Queue | KOReader Menu |
| :---: | :---: | :---: | :---: |
| ![Book Details](assets/screenshots/book-details.jpg) | ![Profile and Annual Goal](assets/screenshots/profile-goal.jpg) | ![Offline Queue](assets/screenshots/queue.jpg) | ![KOReader Menu](assets/screenshots/menu.jpg) |

### Highlights (v2.6.0)

- **Reuse Skoob metadata & cover (`skoob_metadata.lua`):** apply title/subtitle, authors, synopsis, publisher, year, ISBN, genres/language, and cover from the linked Skoob edition straight to KOReader's sidecar (`custom_metadata.lua` + `cover.<ext>`) without altering the original file or its hash. Configurable mode (**Ask** / **Always** / **Never**), manual **Update metadata** and **Restore originals** with automatic backup of previous custom metadata/covers.
- **Auto-promote `Want to read` on sync (`skoob_sync.lua`):** syncing progress on a book in your **Want to read** shelf (online or from the offline queue) automatically moves it to **Reading** so Skoob accepts the update instead of returning HTTP 404.
- **Refined e-ink legibility & popup feedback:** higher contrast on Book Details metadata and Reader Popup sync footer, white-to-black Sync button feedback, notifications always rendered above the popup, and accurate estimated reading hours.
- **Optional Z-Library integration (`skoob_zlibrary.lua`):** disabled by default; adds a **Download** button on Book Details (dimmed when off, prompts to enable or install `zlibrary.koplugin`). Supports **Search results** (default) and **Auto-download** modes, searching ISBN first with `title + author` fallback and reusing Z-Library's filters, session, and pagination.
- **Enriched Book Details:** larger cover, fixed Skoob 5.7.1 synopsis (`details.about.description`), community rating card (average, stars, total ratings, 5★–1★ distribution), and estimated reading time alongside publisher/ISBN.
- **Redesigned Profile & Goal:** circular masked avatar (no corner bleed), cleaner high-contrast editorial layout, yearly **Ratings** / **Reviews** counts, and top 3 **Most read genres**.
- **Passwordless e-mail link login (`skoob_link_login.lua`):** supports both legacy e-mail + password accounts and new Skoob accounts via e-mail login link — with a temporary local Wi-Fi QR page to paste the link from your phone (plus manual fallback and automatic SendGrid redirect resolution).

- **Direct `paintTo` UI & Scroll Engine (`skoob_canvas.lua`, `skoob_scroll.lua`):** crisp e-ink contrast, real vertical scrolling (swipe, partial-repaint scrollbar drag, `PgFwd`/`PgBack` keys), bounded cover cache (24 entries), and zero `VerticalGroup`/`HorizontalGroup` nesting.
- **Full-screen Central Hub (`skoob_hub.lua`, `skoob_hub_pages.lua`):** bottom tab bar (`Shelf`, `Search`, `Profile`, `Queue` with offline badge), cover grid & hairline list, local sorting, background cover queue, hold context sheet, infinite pagination, scrollable profile with monthly bar chart, expandable synopsis, spoiler tap-to-reveal, and pill toggle settings.
- **Quick Reader Popup (`skoob_popup.lua`):** compact modal inside the reader with disconnected/unlinked/linked states, circular quick actions (`Sync`, `Comment`, `Status`, `Rate`), `Details & comments`, and `Open Skoob Hub`.
- **Adaptive Theme (`skoob_theme.lua`):** crisp grayscale e-ink, `#1D9BF0` color mode, automatic `night_mode`, and optional `common/ui/accent` interop when ZenOS is installed.
- **22 monochrome SVG icons** in `skoob.koplugin/icons/` with text fallbacks.
- **Dispatcher actions:** `skoob_open_panel`, `skoob_open_shelf`, `skoob_open_profile`, `skoob_sync_now`, `skoob_link_book`, `skoob_set_status`.
- **Localization:** English base strings + **Brazilian Portuguese** in `skoob.koplugin/l10n/pt_BR.lua`.

### Installation

#### Via Storefront / AppStore / ZenPM
Search for `skoob.koplugin` in **Storefront** or **AppStore**, or download `skoob.koplugin.zip` from the [Releases](https://github.com/PedroMachado1/skoob.koplugin/releases) page.

#### Manual
1. Download `skoob.koplugin.zip` from the latest release.
2. Extract `skoob.koplugin/` into your KOReader `plugins/` directory:
   - Kindle: `/mnt/us/koreader/plugins/skoob.koplugin/`
   - Kobo: `/.adds/koreader/plugins/skoob.koplugin/`
   - Android: `/sdcard/koreader/plugins/skoob.koplugin/`
   - Linux: `~/.config/koreader/plugins/skoob.koplugin/`
3. Restart KOReader.
4. Open **Tools → Skoob → Open Skoob Panel** (opens the **Central Hub** outside a book, or the **Quick Popup** while reading).

### Sign in

- **Legacy accounts (with password):** enter your e-mail and password, then tap **Sign in**.
- **New accounts (passwordless e-mail link):**
  1. Enter your e-mail and tap **Sign in with e-mail link**.
  2. Scan the QR code shown on your e-reader using your phone (same Wi-Fi network).
  3. In the e-mail received from Skoob, **press and hold the “Acessar minha conta” button and copy its link/URL** (do not just click it).
  4. Paste the copied URL into the page opened by the QR code and tap **Connect Kindle**.
  5. *(Optional)* Tap the QR code to close it and paste the link/token manually on the e-reader.

### Development & Tests

```bash
for f in skoob.koplugin/*.lua skoob.koplugin/l10n/*.lua tests/*.lua; do luajit -b "$f" /dev/null; done
luajit tests/test_skoob.lua
zip -r skoob.koplugin.zip skoob.koplugin -x "*.DS_Store"
```

---

## Português (Brasil)

Plugin minimalista e fluido (inspirado na filosofia **ZenLabs / ZenOS / ZenPM**) para sincronizar progresso de leitura, status da estante, avaliações, comentários e acompanhar sua **Meta Anual** do **Skoob** diretamente no **KOReader**.

### Destaques da v2.6.0

- **Reaproveitar metadados e capa do Skoob (`skoob_metadata.lua`):** aplica título/subtítulo, autor, sinopse, editora, ano, ISBN, gêneros/idioma e capa da edição vinculada direto no sidecar do KOReader (`custom_metadata.lua` + `cover.<ext>`), sem alterar o arquivo original nem o hash. Modo configurável (**Perguntar** / **Sempre** / **Nunca**), botões **Atualizar metadados** e **Restaurar originais** nos Detalhes do Livro com backup automático de metadados/capa anteriores.
- **Promoção automática de “Quero ler” ao sincronizar (`skoob_sync.lua`):** ao sincronizar progresso de um livro na estante **Quero ler** (ao vivo ou na fila offline), o plugin move automaticamente para **Lendo**, evitando erro HTTP 404.
- **Mais contraste no e-ink e feedback no popup:** maior contraste nos metadados dos Detalhes do Livro e no rodapé de sincronização do popup, botão **Sincronizar** branco que fica preto durante o envio, avisos sempre por cima do popup e tempo estimado em horas corrigido.
- **Integração opcional com Z-Library (`skoob_zlibrary.lua`):** desativada por padrão; exibe o botão **Baixar** nos Detalhes do Livro (apagado quando desligada, pergunta se deseja ativar ou avisa para instalar o `zlibrary.koplugin`). Suporta os modos **Abrir busca** (padrão) e **Download automático**, buscando por ISBN com fallback para `título + autor` e reaproveitando filtros, sessão e paginação do Z-Library.
- **Detalhes do Livro aprimorados:** capa maior, sinopse corrigida para o formato `SectionResponse` do Skoob 5.7.1 (`details.about.description`), card de avaliação geral (média, estrelas, total e distribuição 5★–1★) e tempo estimado de leitura junto à editora/ISBN.
- **Perfil e Meta reformulados:** avatar circular com recorte real (sem vazar nos cantos), layout editorial de alto contraste, contagem anual de **Avaliações** / **Resenhas** e **Gêneros mais lidos** (top 3).
- **Login por link no e-mail (`skoob_link_login.lua`):** suporte tanto às contas antigas (e-mail + senha) quanto às contas novas sem senha, com QR code local no Wi-Fi para colar o link pelo celular (além de fallback manual e resolução automática do redirect do SendGrid).

- **Motor gráfico direto em `paintTo` (`skoob_canvas.lua`, `skoob_scroll.lua`):** alto contraste em telas e-ink (branco puro, tinta preta, bordas finas, pílulas sólidas), rolagem vertical real (swipe, arraste parcial da scrollbar sem re-renderizar cards, botões físicos `PgFwd`/`PgBack`) e zero dependência de `VerticalGroup`/`HorizontalGroup`.
- **Hub Central em tela cheia (`skoob_hub.lua`, `skoob_hub_pages.lua`):**
  - **Estante:** Grade de capas grandes (3 colunas) com badges discretos nos cantos (`%`, `✓`, páginas) e Lista limpa com divisórias horizontais, filtros, ordenação local, busca, carregamento contínuo em background e menu contextual ao segurar o dedo no livro (`hold`).
  - **Buscar:** busca no Skoob por título ou ISBN (funciona com ou sem livro aberto).
  - **Perfil e Meta Anual:** tela rolável com avatar em cache, meta anual (ritmo atual vs ideal), Paginômetro, sequência diária, média, ritmo e gráfico mensal.
  - **Fila offline:** badge numérico na barra inferior e envio rápido da fila pendente.
  - **Detalhes e Configurações:** sinopse expansível, histórico/comentários com spoiler tocável para revelar e toggles em pílula.
- **Popup rápido no leitor (`skoob_popup.lua`):** capa, progresso, 4 ações circulares (`Sincronizar`, `Comentar`, `Status`, `Avaliar`), atalho para `Detalhes e comentários` e botão `Abrir Hub Skoob`. Também exibe estado enxuto quando desconectado ou sem vínculo.
- **Tema adaptativo e integração opcional com ZenOS (`skoob_theme.lua`):** P&B de alto contraste em e-ink, `#1D9BF0` em cor, `night_mode` automático e leitura segura de `common/ui/accent` se o ZenOS estiver ativo.
- **22 ícones SVG monocromáticos** em `skoob.koplugin/icons/` com fallback textual.
- **Ações no Dispatcher:** `skoob_open_panel`, `skoob_open_shelf`, `skoob_open_profile`, `skoob_sync_now`, `skoob_link_book`, `skoob_set_status`.
- **i18n comunitário:** inglês base + catálogo **Português (Brasil)** em `skoob.koplugin/l10n/pt_BR.lua`.

### Instalação

1. Instale pelo **Storefront** ou **AppStore**, ou baixe `skoob.koplugin.zip` na página de [Releases](https://github.com/PedroMachado1/skoob.koplugin/releases).
2. Caso instale manualmente, extraia a pasta `skoob.koplugin/` dentro de `plugins/` do KOReader:
   - Kindle: `/mnt/us/koreader/plugins/skoob.koplugin/`
   - Kobo: `/.adds/koreader/plugins/skoob.koplugin/`
   - Android: `/sdcard/koreader/plugins/skoob.koplugin/`
   - Linux: `~/.config/koreader/plugins/skoob.koplugin/`
3. Reinicie o KOReader.
4. Acesse **Ferramentas → Skoob → Abrir Painel Skoob** (fora do livro abre o **Hub Central**; dentro do livro abre o **Popup rápido**).

### Como entrar

- **Contas antigas (com senha):** informe e-mail e senha e toque em **Entrar**.
- **Contas novas (link por e-mail, sem senha):**
  1. Informe seu e-mail e toque em **Entrar com link no e-mail**.
  2. Escaneie o QR Code exibido no e-reader usando o celular (na mesma rede Wi-Fi).
  3. No e-mail enviado pelo Skoob, **pressione e segure o botão “Acessar minha conta” e copie a URL/link** (não apenas clique nele).
  4. Cole a URL copiada na página aberta pelo QR Code e toque em **Conectar Kindle**.
  5. *(Opcional)* Toque no QR Code para fechar e colar o link ou token manualmente no e-reader.

## License

[MIT](LICENSE)
