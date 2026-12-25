<p align="center">
  <img src="assets/banner-overview.jpg" alt="Skoob.koplugin × KOReader" width="100%" />
</p>

<h1 align="center">Skoob.koplugin</h1>

<p align="center">
  <strong>Seu Skoob direto no KOReader — progresso, estante, metas, metadados e fila offline em uma interface limpa para e-ink.</strong>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/versão-3.0.0-black.svg" alt="Versão 3.0.0" />
  <img src="https://img.shields.io/badge/plataforma-KOReader-green.svg" alt="KOReader" />
  <img src="https://img.shields.io/badge/licença-MIT-blue.svg" alt="Licença MIT" />
</p>

<p align="center">
  <a href="#-português-brasil">Português (BR)</a> •
  <a href="#-english">English</a> •
  <a href="https://github.com/PedroMachado1/skoob.koplugin/releases">Releases</a>
</p>

> **Aviso:** plugin comunitário não oficial, sem vínculo com o Skoob.
> *Unofficial community plugin, not affiliated with Skoob.*

---

## 🇧🇷 Português (Brasil)

### ✨ O que o plugin faz

- **Estante e Busca:** navegue entre *Lendo*, *Quero ler*, *Lidos*, *Relendo* e *Abandonados* (em grade ou lista), ordene, pesquise por título/ISBN e **abra livros vinculados direto do Hub**.
- **Sincronização inteligente:** atualiza progresso automaticamente em páginas ou porcentagem, sincroniza **datas reais de leitura** (via `statistics.sqlite3` ou edição manual, inclusive em livros antigos/releituras), protege contra saltos e regressões, aproveita status/nota nativos do KOReader, publica comentários (com spoiler opcional) e funciona offline com fila ordenada.
- **Metadados e capa do Skoob:** aplica título/subtítulo, autor, sinopse, editora, ano, ISBN, gêneros/idioma e capa direto no sidecar do KOReader — sem alterar o arquivo original — com backup e botão para restaurar originais.
- **Perfil e Meta Anual:** acompanhamento da meta do ano, Paginômetro, sequência diária, média de notas, avaliações/resenhas, gráfico mensal e top 3 gêneros mais lidos.
- **Feito para e-ink:** alto contraste, rolagem fluida (swipe, scrollbar e botões físicos), popup rápido dentro do livro, suporte a *night mode*, gesto superior para abrir a central de comandos do KOReader/ZenOS e integração opcional com **Z-Library** (`zlibrary.koplugin`).
- **Acesso rápido:** ações no Dispatcher (`Abrir Painel`, `Abrir Estante`, `Abrir Perfil`, `Sincronizar`, `Vincular livro`, `Alterar status`) para usar em gestos ou atalhos de launchers como ZenOS e SimpleUI.

### 🖼️ Visual

<p align="center">
  <img src="assets/showcase-01-estante.jpg" alt="Minha Estante no E-reader" width="100%" />
</p>
<p align="center">
  <img src="assets/showcase-02-detalhes.jpg" alt="Detalhes do Livro, Sinopses e Avaliações" width="100%" />
</p>
<p align="center">
  <img src="assets/showcase-03-metas-offline.jpg" alt="Metas, Estatísticas e Fila Offline" width="100%" />
</p>

<details>
  <summary>Ver fotos reais no Kindle</summary>
  <br />
  <p align="center">
    <img src="assets/screenshots/reader-popup.jpg" width="31%" alt="Popup no leitor" />
    <img src="assets/screenshots/shelf-reading.jpg" width="31%" alt="Estante Lendo" />
    <img src="assets/screenshots/book-details.jpg" width="31%" alt="Detalhes do Livro" />
  </p>
  <p align="center">
    <img src="assets/screenshots/profile-goal.jpg" width="31%" alt="Perfil e Meta" />
    <img src="assets/screenshots/queue.jpg" width="31%" alt="Fila Offline" />
    <img src="assets/screenshots/menu.jpg" width="31%" alt="Menu do KOReader" />
  </p>
</details>

### 🆕 Novidades da v3.0.0

- **Auditoria completa e validação ao vivo:** compatibilidade com os schemas reais da API de produção do Skoob (`authors`/`genres` em `{ items }`, `about.items` por `type` para ano/tempo de leitura, `time_since_posted` no histórico e citações próprias via `user.is_my_profile` + `item.text`).
- **Sincronização, auth e fila mais resilientes:** proteção contra portal cativo, normalização de refresh 403, limpeza de dados ao trocar de conta ou desvincular, proteção contra regressão de `rereading`, eliminação de *poison pills* na fila, `pending_delete` para exclusões offline de citações, preservação de itens adicionados durante o flush e validação estrita de datas/JWT.
- **Metadados, capas, Z-Library e i18n:** evento `BookMetadataChanged`, gêneros separados por quebra de linha em `keywords`, validação de magic bytes/cabeçalhos nas capas, retry seguro no Z-Library, traduções avaliadas em tempo de renderização (sem cache no `require`) e fallback `conntrack`/`state` no `iptables` do login por link.
- **Polimento e-ink e testes:** remoção da dupla inversão no modo noturno monocromático (delegado ao KOReader), melhor contraste/espaçamento de cards e barras de avaliação, helpers UTF-8 e 13 novos grupos de testes de regressão.

### 🆕 Novidades da v2.9.0

- **Citações (destaques ↔ Skoob):** envie destaques direto do menu de seleção do KOReader (**Citar no Skoob**) com modal de prévia/edição, cor do card (7 cores do Skoob mapeadas a partir da cor do destaque) e comentário opcional.
- **Tela de Citações:** gerencie destaques locais e suas citações publicadas (listar, criar, editar, excluir e envio em lote) em Detalhes do Livro e no Menu do leitor, com fila offline completa.
- **Configurações de citações:** auto-envio opcional (desligado por padrão, perguntando na primeira vez sobre destaques antigos), inclusão opcional de pág./capítulo e cor padrão configurável.

### 🆕 Novidades da v2.8.0

- **Datas de leitura reais:** extrai início e término direto do `statistics.sqlite3` do KOReader (ignorando reaberturas rápidas) e permite editar datas e releituras em Detalhes, Estante e Menu.
- **Livros já lidos e antigos:** detecta livros concluídos no KOReader ao vincular/sincronizar, marca como *Lido* com as datas reais (sem criar histórico falso de hoje) e bloqueia *auto-sync* em livros *Lidos*/*Abandonados* (exceto em *Relendo*).
- **Sync mais seguro:** proteção anti-salto e anti-regressão de progresso (local e remoto), sincronização de status/nota nativos do KOReader (`summary`) e toggles correspondentes no Hub e no Menu.

### 📦 Instalação

**Pelas lojas:** pesquise `skoob.koplugin` no **AppStore**, **Storefront** ou **ZenPM**.

**Manual:**
1. Baixe `skoob.koplugin.zip` na página de [Releases](https://github.com/PedroMachado1/skoob.koplugin/releases).
2. Extraia a pasta `skoob.koplugin/` dentro de `plugins/` do KOReader:
   - **Kindle:** `/mnt/us/koreader/plugins/`
   - **Kobo:** `/.adds/koreader/plugins/`
   - **Android:** `/sdcard/koreader/plugins/`
   - **Linux:** `~/.config/koreader/plugins/`
3. Reinicie o KOReader e acesse **Ferramentas → Skoob → Abrir Painel Skoob**.

### 🔑 Como entrar

- **Contas antigas (com senha):** informe e-mail e senha e toque em **Entrar**.
- **Contas novas (sem senha):**
  1. Informe seu e-mail e toque em **Entrar com link no e-mail**.
  2. Escaneie o QR Code com o celular (mesma rede Wi-Fi).
  3. No e-mail do Skoob, **pressione e segure o botão “Acessar minha conta” e copie o link** (não apenas clique).
  4. Cole na página aberta pelo QR Code e toque em **Conectar Kindle** (ou feche o QR e cole manualmente no e-reader).

---

## 🇺🇸 English

### ✨ Features

- **Bookshelf & Search:** browse *Reading*, *Want to read*, *Read*, *Rereading*, and *Abandoned* shelves (grid or list), sort, search by title/ISBN, and **open linked books directly from the Hub**.
- **Smart Sync & Offline Queue:** auto-sync progress in pages or percentage, sync **real reading dates** (from `statistics.sqlite3` or manual editing, including older books and rereads), guard against jumps and regressions, sync native KOReader status/ratings, post comments (with optional spoiler tag), and queue changes offline in order.
- **Skoob Metadata & Cover Reuse:** apply title/subtitle, author, synopsis, publisher, year, ISBN, genres/language, and cover to KOReader's sidecar (`custom_metadata.lua` + `cover.<ext>`) without touching the original file — with automatic backup and one-tap restore.
- **Profile & Annual Goal:** annual reading goal pace, Pagemeter, daily streak, average rating, yearly ratings/reviews, monthly chart, and top 3 genres.
- **Built for e-ink:** high-contrast direct `paintTo` UI, smooth scrolling, compact reader popup, `night_mode`, top-edge swipe to open KOReader/ZenOS controls, and optional **Z-Library** integration (`zlibrary.koplugin`).
- **Dispatcher actions:** `skoob_open_panel`, `skoob_open_shelf`, `skoob_open_profile`, `skoob_sync_now`, `skoob_link_book`, `skoob_set_status` — great for gestures and launchers like ZenOS or SimpleUI.

### 🆕 What's new in v3.0.0

- **Full audit & live API verification:** fixed compatibility with real production Skoob API schemas (`authors`/`genres` `{ items }` wrappers, `about.items` lookup by `type` for year/reading time, `time_since_posted` history entries, and own-quote detection via `user.is_my_profile` + `item.text`).
- **Hardened sync, auth & offline queue:** captive-portal HTML detection, normalized 403 refresh handling, stale state cleanup on account switch/unlink, `rereading` 404 protection, queue poison-pill removal, offline quote `pending_delete` guard, mid-flush append preservation, and strict date/JWT validation.
- **Metadata, covers, Z-Library & i18n:** `BookMetadataChanged` broadcast, newline-separated `keywords`, image magic-byte/header checks for covers, resilient Z-Library search fallback, lazy translation evaluation at render time, and `conntrack`/`state` `iptables` fallback for link login.
- **E-ink polish & regression tests:** removed monochrome night-mode double inversion (delegated to KOReader), improved card/rating-bar spacing and contrast, UTF-8 canvas helpers, and 13 new regression test groups.

### 🆕 What's new in v2.9.0

- **Quotes sync (highlights ↔ Skoob):** send highlights straight from KOReader's `HighlightDialog` (**Quote on Skoob**) with a preview/edit dialog, optional comment, and Skoob's 7 card colors mapped from your highlight color.
- **Quotes page:** manage local highlights and your posted Skoob quotes (list, create, edit, delete, and batch send pending) from Book Details and the Reader Main Menu, with full offline queue support.
- **Quote settings:** opt-in auto-send for new highlights (off by default, prompting once for existing highlights), optional page/chapter reference, and configurable default card color.

### 🆕 What's new in v2.8.0

- **Reading dates sync:** extracts real start/finish dates from KOReader's `statistics.sqlite3` (ignoring brief accidental opens) and adds manual editing for single reads and rereads in Book Details, Bookshelf, and Main Menu.
- **Finished & older books flow:** detects already-finished books when linking/syncing, marks them as *Read* with their actual dates (without posting a bogus today history entry), and skips auto-sync on *Read*/*Abandoned* books (except *Rereading*).
- **Safer general sync:** anti-jump and anti-regression progress guards (local and remote), native KOReader `summary` status/rating sync, and matching Settings toggles in both Hub and Main Menu.

### 📦 Install & Sign in

Install via **AppStore**, **Storefront**, or **ZenPM**, or extract `skoob.koplugin.zip` from [Releases](https://github.com/PedroMachado1/skoob.koplugin/releases) into KOReader's `plugins/` folder and restart.

- **Legacy accounts:** sign in with e-mail and password.
- **Newer passwordless accounts:** use **Sign in with e-mail link** (scan the Wi-Fi QR code, press-and-hold **“Acessar minha conta”** in the Skoob e-mail to copy the URL, and paste it — or paste manually on the e-reader).

### 🛠️ Development & Tests

```bash
for f in skoob.koplugin/*.lua skoob.koplugin/l10n/*.lua tests/*.lua; do luajit -b "$f" /dev/null; done
luajit tests/test_skoob.lua
zip -r skoob.koplugin.zip skoob.koplugin -x "*.DS_Store"
```

## Licença / License

[MIT](LICENSE)
