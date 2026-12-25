# Changelog

## 2.9.0 — 2026-12-25

- **Quotes / Citações sync (`skoob_quotes.lua`, `skoob_api.lua`, `skoob_sync.lua`, `skoob_settings.lua`, `skoob_hub.lua`, `skoob_hub_pages.lua`, `main.lua`):**
  - Added full Skoob v1 quotes API support: `GET v1/book/{edition_id}/quotes`, `POST v1/book/quotes`, `PUT v1/book/quotes/{feed_id}`, and `DELETE v1/book/{edition_id}/quotes/{id_feed_book_options}`.
  - Added **Quote on Skoob** button in KOReader's `HighlightDialog` (preview/edit modal with quote text, optional comment, and Skoob's 7 card colors).
  - Added **Quotes** page in Book Details and Reader Main Menu with **Highlights** (local annotations from open doc or sidecar) and **Skoob** (only the current user's quotes, with Edit/Delete actions and batch send for pending highlights).
  - Mapped KOReader highlight colors to Skoob's 7 `QuoteColorOptions` with configurable default fallback (`#0372C6` Blue).
  - Added offline queue support (`quote_create`, `quote_update`, `quote_delete`) with queue deduplication and display on the Queue tab; deleting a local highlight never deletes the remote quote.
  - Added **Auto-send highlights as quotes** (off by default, with a one-time prompt for existing highlights), **Include page/chapter in quotes** (off by default), and **Default quote color** in both Hub Settings and KOReader Main Menu.
- **Translations & tests (`l10n/pt_BR.lua`, `tests/test_skoob.lua`):** added PT-BR translations and unit tests covering quote API contract, color mapping, hashing, local extraction, user filtering, offline queue coalescing, Hub Quotes page, and menu parity.

## 2.8.0 — 2026-12-25

- **Reading dates sync (`skoob_stats.lua`, `skoob_api.lua`, `skoob_sync.lua`, `main.lua`, `skoob_hub.lua`, `skoob_hub_pages.lua`):**
  - Added `GET`/`PUT v1/book/{edition_id}/reading-dates` (`YYYY-MM-DDT00:00:00.000-03:00`) using pure civil-date math (safe for pre-1970 years on 32-bit Kindles) and UTC normalization.
  - Automatically extracts real start/finish dates from KOReader's `statistics.sqlite3` (ignoring brief accidental opens `< 30s` / `< 2 pages` and today's reopen on older finished books), with fallback to `summary.modified`.
  - Always performs `GET` + merge + `PUT` preserving existing reading entries and IDs (supports multiple rereads), skips `PUT` when unchanged, and queues offline updates in the outbox (ordered after `status`/`progress`).
  - Added manual reading dates editor in Book Details, Bookshelf hold context menu, and Reader Main Menu, with a **Use KOReader dates** shortcut and support for editing individual reread entries.
  - Added `reading_dates` display on the Queue tab and a dedicated `on_detail_dates` callback isolated per page in `SkoobHub`.
- **Finished & older books flow (`skoob_sync.lua`, `main.lua`):**
  - Added `Sync:syncFinishedBook` so already-finished books update status to `read` + real reading dates (+ optional native rating) **without** calling `POST v1/book/history` dated today.
  - Prompts to sync as **Read** (or **Edit dates & sync**) when linking or manually syncing a book already finished in KOReader, and disables `auto_sync` for `read`/`abandoned` books (except when status is `rereading`).
  - Rearms `auto_sync` when switching a linked book to `rereading` and cancels it when switching to `read`/`abandoned`.
- **General sync safeguards & native summary sync (`skoob_stats.lua`, `skoob_sync.lua`, `main.lua`, `skoob_dialogs.lua`):**
  - Added anti-jump `PositionTracker` (requires 3 small forward turns after a sudden jump before confirming a new anchor).
  - Added local and remote progress anti-regression guard with confirmation dialog on manual sync; switching to `rereading` resets progress tracking and sets `reread_since`.
  - Added automatic `started_at` backfill on progress sync and native KOReader `summary.status` / `summary.rating` sync.
  - Added **Sync reading dates** and **Sync KOReader status & rating** toggles (default on) in both Hub Settings and KOReader Main Menu.
  - Fixed `Dialogs.withLoading` to forward 4 return values so `reading_dates` is never dropped when loading Book Details.
- **Translations & tests (`l10n/pt_BR.lua`, `tests/test_skoob.lua`):** added 36 PT-BR translations (0 missing keys) and unit tests covering date parsing, mock SQLite extraction, anti-jump, API contract, reread merge, `syncFinishedBook`, outbox ordering, anti-regression, `withLoading` 4-value return, and UI parity.

## 2.7.0 — 2026-12-24

- **Open linked books directly from the Hub (`main.lua`, `skoob_hub_pages.lua`, `l10n/pt_BR.lua`):**
  - Added **Read book** (`Abrir livro`) as the primary button on Book Details and at the top of the Bookshelf hold context menu when a book has a saved local `doc_path` and isn't currently open.
  - Switches documents inside the reader via `ui:switchDocument(doc_path)` or opens from the File Manager via `ReaderUI:showReader(doc_path)` after closing the Hub cleanly.
  - Checks file existence before opening and offers to clear only the stale `doc_path` (preserving `edition_id`, `status`, `rating`, and sync progress) if the file was moved or deleted.
- **Top-edge swipe command center support (`skoob_hub.lua`, `main.lua`):**
  - Removed `stop_events_propagation = true` from `SkoobHub` and delegated downward swipes starting in the top edge zone (`<= 12.5%` / `64px` scaled) to `ui.menu:onSwipeShowMenu(ges)` (passing through to `active_widgets` when unhandled) so KOReader/ZenOS quick controls open normally.
- **Safer link replacement & isolated page callbacks (`main.lua`, `skoob_hub.lua`, `skoob_hub_pages.lua`, `l10n/pt_BR.lua`):**
  - `linkBook()` now prompts a `ConfirmBox` before replacing an existing link to a different edition (preventing accidental overwrites when browsing another book in the Hub while Book A is open). `on_linked` runs only after confirmation.
  - Shows outlined **Change linked edition** instead of solid **Link this edition** when the open book is already linked to another edition.
  - Stored `book_detail` callbacks per entry in `page_stack` and restored them via `applyTopPageCallbacks()` on `init()`, `pushPage()`, and `popPage()` so going Back never executes another book's callbacks.
- **Docs & showcase (`README.md`, `assets/`):** refreshed README with Portuguese-first layout, cleaner summary, and 4 new showcase images.

## 2.6.0 — 2026-12-23

- **Reuse Skoob metadata & cover for downloaded books (`skoob_metadata.lua`, `skoob_settings.lua`, `skoob_covers.lua`, `main.lua`, `skoob_hub_pages.lua`):**
  - Writes Skoob metadata (`title` with non-duplicated `subtitle`, `authors`, clean synopsis + `Publisher • Year • ISBN` footer, `publisher`, `year`, `identifiers`, `language`, `keywords`) into KOReader's sidecar `custom_metadata.lua` (`custom_props`) and saves the edition cover as `<sidecar>/cover.<ext>` — leaving the original ebook file and its `partial_md5_checksum` untouched.
  - Invalidates KOReader caches immediately via `InvalidateMetadataCache` broadcast, open `doc_settings` cache reset, `ui.doc_props` sync, and optional `BookInfoManager:deleteBookInfo`.
  - Added **Update book metadata** preference in both Hub Settings and KOReader Main Menu (**Ask** default, **Always**, **Never**), with a 3-choice prompt (**Apply**, **Always apply**, **Not now**) when linking an edition.
  - Added **Update metadata** and **Restore originals** actions on Book Details (for books open in the reader and for already-linked books accessed from the Bookshelf once `doc_path` is recorded).
  - Backs up any pre-existing `custom_props` and custom cover once before overwriting, restores the exact previous state (or cleans up Skoob-created sidecar files) on restore, and cleans up backup cover files on unlink/disconnect.
  - Offline/failed cover downloads still apply text metadata, mark cover as pending, and allow retrying once back online (`Covers:clearFailed` + `force_retry`).
- **Auto-promote `Want to read` books on sync (`skoob_sync.lua`, `main.lua`):**
  - Automatically promotes `want_to_read` books to `reading` before sending reading history and retries HTTP 404 once after promoting — both during live sync and when flushing the offline queue (`flushOutbox`).
  - Fixed accidental global `_` write in `Sync:flushOutbox` and updated Book Details/Bookshelf status when a book is auto-promoted.
- **Reader Popup & Book Details polish (`skoob_popup.lua`, `skoob_hub_pages.lua`, `main.lua`):**
  - Reader Popup **Sync** circle button now renders white by default and turns black while syncing.
  - Deferred toast notifications after popup refresh so sync/status/rating/comment messages always appear on top of the popup.
  - Fixed reading time extraction so dates from `reading_journey` (e.g. `16/01/2026`) are never displayed as reading duration, falling back to estimated hours (`~Xh Ym`).
  - Improved e-ink text contrast (`pal.ink`) on Book Details metadata lines (publisher, ISBN, reading time, subtitle, progress) and Reader Popup sync footer, and widened rating distribution labels (`4.5 ★`).
- **Translations & tests (`l10n/pt_BR.lua`, `tests/test_skoob.lua`):** added PT-BR translations (0 missing keys) and unit tests covering metadata formatting, backup/restore, cache invalidation, cover retry, `flushOutbox` 404 promotion, popup feedback, reading time date filtering, and menu parity.

## 2.5.0 — 2026-12-23

- **Optional Z-Library integration (`skoob_zlibrary.lua`, `skoob_settings.lua`, `main.lua`, `skoob_hub_pages.lua`, `icons/download.svg`):**
  - Disabled by default; always visible in Book Details (dimmed when disabled) and prompts to enable when `zlibrary.koplugin` is detected (or warns to install it when missing).
  - Supports **Search results** (default) and **Auto-download** modes in Settings (both Hub and KOReader menu), hidden until integration is enabled.
  - Queries ISBN-13 / ISBN-10 first with automatic fallback to `title + author`, reusing the user's Z-Library filters, session, pagination, and search history.
  - Handles offline state, missing Z-Library login (opens Z-Library login and resumes), `Access denied` (single re-login attempt), and no-results fallback (offers manual search prefilled with the title).
  - Responsive 2×2 action button wrapping in Book Details on narrow screens when 4 actions are shown.
- **Enriched Book Details (`skoob_hub_pages.lua`, `skoob_theme.lua`):**
  - Fixed synopsis parsing for Skoob 5.7.1 `SectionResponse` (`details.about.description`) with legacy string and `description`/`synopsis` fallbacks.
  - Added community rating card (`details.ratings`: average rating, stars, total ratings count, and 5★–1★ distribution bars).
  - Added estimated reading time in the metadata header alongside ISBN/publisher (reads `details.about.items`, `options.calculated_reading_time.finish_pages_time_label`, `details.reading_journey`, or estimates at ~40 pages/hour).
  - Larger cover (`126×186` scaled), subtitle support, higher e-ink contrast, and dynamic header height to avoid overlapping action buttons.
- **Profile & Annual Goal redesign (`skoob_canvas.lua`, `skoob_hub_pages.lua`, `main.lua`):**
  - Fixed square avatar corner bleed with circular scanline background masking in `Canvas.avatar`.
  - Cleaner editorial layout with higher e-ink contrast across `@username`, annual goal details, reading rhythm, and active monthly chart labels.
  - Added yearly **Ratings** and **Reviews** counts (`ratings.first_value`, `reviews.first_value`) and top 3 **Most read genres** (`most_read_genres`).
- **Translations & tests (`l10n/pt_BR.lua`, `tests/test_skoob.lua`):** added PT-BR translations and unit tests for Z-Library bridge, dimmed Download button, enriched Book Details, circular avatar mask, and Profile redesign.

## 2.1.2 — 2026-12-22

- **Remember login toggle (`skoob_settings.lua`, `main.lua`):** added an opt-in **Remember login: Off/On** button in the sign-in dialog to save and prefill e-mail (and password for legacy accounts). Saved credentials persist across session expiry, are cleared if toggled off on sign-in, and are removed on disconnect.
- **Clearer link-copy instructions (`skoob_link_login.lua`, `README.md`, `l10n/pt_BR.lua`):** explicitly instructs users to press and hold the **“Acessar minha conta”** button in the Skoob e-mail and copy its URL/link rather than clicking it.

## 2.1.1 — 2026-12-22

- **Support Skoob SSO magic-link format (`skoob_api.lua`):** `Api.extractEmailToken` now parses `skoob://request-auth/<token>` deep links and nested `/pt/sso?link=...` redirect URLs in addition to `?emailToken=`, `?token=`, and raw tokens.
- **Kindle firewall fix (`skoob_link_login.lua`):** opens temporary `iptables` `INPUT`/`OUTPUT` rules on Kindle devices for the ephemeral local receiver port and removes them idempotently on close/stop (matching KOReader's `SSH.koplugin` / `httpinspector.koplugin`), and increases `listen` backlog to `8`.
- **Tests (`tests/test_skoob.lua`):** added unit tests for `skoob://request-auth/`, nested `sso?link=` URLs, rejection of unrelated deep links, and Kindle firewall rule add/remove idempotency.

## 2.1.0 — 2026-12-22

- **Passwordless e-mail link sign-in (`skoob_api.lua`, `skoob_link_login.lua`, `main.lua`):** added **"Sign in with e-mail link"** for newer Skoob accounts alongside legacy e-mail + password login.
  - Sends login link via `POST v2/user/request-token` and completes sign-in via `POST v2/user/signin`.
  - Extracts `emailToken` from direct URLs, fallback `token`, raw token strings, or Skoob/SendGrid click-tracking redirects (`HEAD` with `redirect = false`, restricted to `*.skoob.com.br` hosts, no auth/device headers sent).
  - Spins up a temporary nonce-protected local HTTP receiver (`QRMessage` on Wi-Fi) so users can paste the long e-mail link from their phone, with automatic manual input fallback on close, timeout, or when no local IP is available.
  - Stops the local receiver cleanly on document close / suspend (`leaveQuietly()`).
- **Translations & tests (`l10n/pt_BR.lua`, `tests/test_skoob.lua`):** added Brazilian Portuguese translations for all new login strings and unit tests for token extraction, redirect resolution, SSRF guard, request/sign-in endpoints, and the local HTTP receiver lifecycle.

## 2.0.0 — 2026-12-21

- **ZenLabs redesign (`skoob_canvas.lua`, `skoob_scroll.lua`):** direct `paintTo` rendering engine with crisp high-contrast e-ink palette (pure white/black, hairline dividers, solid pill buttons), real vertical scrolling (swipe, partial-repaint scrollbar drag, `PgFwd`/`PgBack`), viewport culling, UTF-8 safe wrapping/ellipsizing, bounded scaled-cover cache (24 entries), and `pcall` fallbacks for `blitbuffer` / `ImageWidget`.
- **Full-screen Central Hub (`skoob_hub.lua`, `skoob_hub_pages.lua`):** persistent 3-zone shell with bottom tab bar (`Shelf`, `Search`, `Profile`, `Queue` with numeric badge), inline offline/error states (Hub always opens even offline), background sequential cover download queue, ZenOS-style 3-column cover grid with minimal corner badges, hairline list view, local sorting, infinite pagination, hold context sheet, swipe-from-left-edge back navigation, scrollable profile with monthly bar chart, expandable synopsis, tap-to-reveal spoilers, and toggle-switch settings.
- **Quick Reader Popup (`skoob_popup.lua`):** compact ZenOS-style modal inside the reader supporting disconnected, unlinked, and linked states, 4 circular quick actions (`Sync`, `Comment`, `Status`, `Rate`), `Details & comments`, and `Open Skoob Hub`.
- **Zen modal sheets (`skoob_dialogs.lua`):** rebuilt `StatusPicker`, `RatingPicker`, `BookContextSheet`, `ShelfFilterSheet`, `SortSheet`, and `ActionsSheet` in direct `paintTo` style.
- **Icons & ZenOS accent interop (`skoob_theme.lua`, `icons/*.svg`):** added 20 outline monochrome SVG icons (21 total including `skoob_mark.svg`) and optional safe integration with ZenOS `common/ui/accent`.
- **Retired legacy UI modules:** removed `skoob_panel.lua`, `skoob_shelf.lua`, `skoob_book_detail.lua`, `skoob_profile.lua`, and `skoob_ui.lua`.
- **Expanded test suite (`tests/test_skoob.lua`):** added unit tests for theme/accent, UTF-8 wrapping, rounded-rect/image fallbacks, cache cap, hitboxes, scroll culling/drag rects, dialogs, popup states, hub tabs/spoilers/pagination/timer cancellation, offline Hub entry, stale `active_hub` guard, and `pt_BR` i18n parity.

## 1.0.0 — 2026-12-21

- **Hybrid Skoob-inspired UI:** floating quick card inside the reader + full-screen **Bookshelf** and **Profile & Reading Goal** screens.
- **Bookshelf:** toggleable **Grid** (3×2 covers) and **List** views, status filter pills, search, pagination, and linked reading progress bars.
- **Book Details:** cover, metadata, status badge, rating stars, progress bar, expandable synopsis, recent reading history with spoiler masking, and quick actions.
- **Profile & Annual Goal:** cached avatar, goal pace bar, Pagemeter, daily streak, average rating, reading rhythm, and monthly chart.
- **Smart sync & i18n:** adaptive theme, English source strings + `l10n/pt_BR.lua`, and 6 Dispatcher actions.
