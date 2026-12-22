# Changelog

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
