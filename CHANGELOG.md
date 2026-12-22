# Changelog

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
