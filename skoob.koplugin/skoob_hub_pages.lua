local Canvas = require("skoob_canvas")
local I18n = require("skoob_i18n")
local Scroll = require("skoob_scroll")
local Theme = require("skoob_theme")

local _ = I18n._
local T = I18n.T

local Pages = {}

local SYNOPSIS_SHORT = 240

local function stripHtml(text)
    if type(text) ~= "string" then
        return ""
    end
    local clean = text:gsub("<br%s*/?>", "\n"):gsub("<[^>]+>", "")
    clean = clean:gsub("&nbsp;", " "):gsub("&amp;", "&"):gsub("&quot;", '"'):gsub("&#39;", "'")
    clean = clean:gsub("[ \t]+", " "):gsub("\n%s+", "\n"):gsub("^%s+", ""):gsub("%s+$", "")
    return clean
end

local function drawCenteredState(hub, bb, x, y, w, h, pal, m, opts)
    opts = opts or {}
    local icon_sz = Theme.s(42)
    local total_h = icon_sz + m.gap_md + Theme.s(28) + (opts.subtitle and Theme.s(46) or 0) + (opts.btn_label and (m.gap_md + Theme.s(44)) or 0)
    local cy = y + math.max(Theme.s(24), math.floor((h - total_h) / 2))

    if opts.icon then
        Canvas.icon(bb, opts.icon, x + math.floor((w - icon_sz) / 2), cy, icon_sz, { pal = pal })
        cy = cy + icon_sz + m.gap_md
    end
    Canvas.centerText(bb, opts.title or "", x + m.pad, cy, w - m.pad * 2, Theme.s(28), Theme.face("heading"), pal.ink, { bold = true })
    cy = cy + Theme.s(28)
    if opts.subtitle and opts.subtitle ~= "" then
        Canvas.textBox(bb, opts.subtitle, x + m.pad * 2, cy + Theme.s(4), w - m.pad * 4, 2, Theme.s(20), Theme.face("small"), pal.muted, { align = "center" })
        cy = cy + Theme.s(46)
    end
    if opts.btn_label and opts.btn_cb then
        cy = cy + m.gap_md
        local bw = math.min(w - m.pad * 4, Theme.s(220))
        local bh = Theme.s(44)
        local bx = x + math.floor((w - bw) / 2)
        Canvas.pill(bb, bx, cy, bw, bh, opts.btn_label, {
            active = opts.btn_active ~= false,
            pal = pal,
            face = Theme.face("body"),
        })
        Canvas.hit(hub, bx, cy, bw, bh, opts.btn_cb, opts.btn_id or "state_btn")
    end
end

function Pages.drawDisconnected(hub, bb, x, y, w, h, pal, m)
    local mark_sz = Theme.s(64)
    local block_h = mark_sz + m.gap_md + Theme.s(30) + Theme.s(64) + m.gap_lg + Theme.s(46) + m.gap_sm + Theme.s(44)
    local cy = y + math.max(Theme.s(30), math.floor((h - block_h) / 2))

    local mx = x + math.floor((w - mark_sz) / 2)
    if not Canvas.icon(bb, "skoob_mark", mx, cy, mark_sz, { pal = pal, invert = false }) then
        Canvas.box(bb, mx, cy, mark_sz, mark_sz, { background = pal.button_bg, border = false, radius = Theme.s(14) })
        Canvas.centerText(bb, "S", mx, cy, mark_sz, mark_sz, Theme.face("title"), pal.button_text, { bold = true })
    end
    cy = cy + mark_sz + m.gap_md
    Canvas.centerText(bb, "Skoob", x, cy, w, Theme.s(30), Theme.face("title"), pal.ink, { bold = true })
    cy = cy + Theme.s(30) + m.gap_xs
    Canvas.textBox(
        bb,
        _("Connect your Skoob account to sync reading progress, track your annual goal, browse your bookshelf, and rate books right from KOReader."),
        x + m.pad * 2,
        cy,
        w - m.pad * 4,
        3,
        Theme.s(21),
        Theme.face("small"),
        pal.muted,
        { align = "center" }
    )
    cy = cy + Theme.s(64) + m.gap_lg

    local bw = math.min(w - m.pad * 4, Theme.s(300))
    local bx = x + math.floor((w - bw) / 2)
    Canvas.pill(bb, bx, cy, bw, Theme.s(46), _("Sign in to Skoob"), { active = true, pal = pal, face = Theme.face("body") })
    Canvas.hit(hub, bx, cy, bw, Theme.s(46), function()
        if hub.on_login then hub.on_login() end
    end, "login")
    cy = cy + Theme.s(46) + m.gap_sm

    Canvas.pill(bb, bx, cy, bw, Theme.s(44), _("Settings"), { active = false, pal = pal, icon = "settings", face = Theme.face("body") })
    Canvas.hit(hub, bx, cy, bw, Theme.s(44), function()
        if hub.on_open_settings then hub.on_open_settings() end
    end, "open_settings")
end

local function drawCornerBadge(bb, x, y, text, icon_name, pal, align_right, container_right)
    local bh = Theme.s(22)
    local pad_h = Theme.s(7)
    local bw
    if icon_name then
        bw = Theme.s(24)
    else
        bw = math.max(Theme.s(28), Canvas.textSize(text, Theme.face("tiny"), 120, true).w + pad_h * 2)
    end
    local bx = align_right and (container_right - bw - Theme.s(5)) or (x + Theme.s(5))
    Canvas.box(bb, bx, y, bw, bh, {
        background = pal.bg,
        border_color = pal.border,
        border_size = 1,
        radius = Theme.s(5),
    })
    if icon_name then
        local isz = Theme.s(14)
        Canvas.icon(bb, icon_name, bx + math.floor((bw - isz) / 2), y + math.floor((bh - isz) / 2), isz, { pal = pal })
    else
        Canvas.centerText(bb, text, bx, y, bw, bh, Theme.face("tiny"), pal.ink, { bold = true })
    end
end

local function sortedItems(items, sort_key)
    if type(items) ~= "table" or not sort_key or sort_key == "default" then
        return items or {}
    end
    local copy = {}
    for i, item in ipairs(items) do
        copy[i] = item
    end
    table.sort(copy, function(a, b)
        if sort_key == "title" then
            return tostring(a.title or a.book_title or ""):lower() < tostring(b.title or b.book_title or ""):lower()
        elseif sort_key == "author" then
            return tostring(a.author or ""):lower() < tostring(b.author or ""):lower()
        elseif sort_key == "rating" then
            return (tonumber(a.rating) or 0) > (tonumber(b.rating) or 0)
        elseif sort_key == "pages" then
            return (tonumber(a.pages) or 0) > (tonumber(b.pages) or 0)
        end
        return false
    end)
    return copy
end

function Pages.drawShelf(hub, bb, x, y, w, h, pal, m)
    local shelf = hub.shelf or {}
    local raw_items = shelf.items or {}

    if shelf.offline and #raw_items == 0 then
        hub.max_scroll = 0
        Scroll.drawScrollbar(hub, bb, 0, 0, pal)
        drawCenteredState(hub, bb, x, y, w, h, pal, m, {
            icon = "sync",
            title = _("Offline"),
            subtitle = _("Could not reach Skoob. Check your connection or open the Queue tab."),
            btn_label = _("Try again"),
            btn_id = "retry",
            btn_cb = function()
                if hub.on_shelf_retry then hub.on_shelf_retry() end
            end,
        })
        return
    end

    if shelf.error and #raw_items == 0 then
        hub.max_scroll = 0
        Scroll.drawScrollbar(hub, bb, 0, 0, pal)
        drawCenteredState(hub, bb, x, y, w, h, pal, m, {
            icon = "shelf",
            title = _("Could not load bookshelf"),
            subtitle = tostring(shelf.error),
            btn_label = _("Try again"),
            btn_id = "retry",
            btn_cb = function()
                if hub.on_shelf_retry then hub.on_shelf_retry() end
            end,
        })
        return
    end

    if #raw_items == 0 then
        hub.max_scroll = 0
        Scroll.drawScrollbar(hub, bb, 0, 0, pal)
        local has_search = shelf.search_term and shelf.search_term ~= ""
        drawCenteredState(hub, bb, x, y, w, h, pal, m, {
            icon = "shelf",
            title = has_search and T(_('No books matched "%1".'), shelf.search_term) or _("No books in this category."),
            subtitle = has_search and _("Try a different term or clear the filter.") or nil,
            btn_label = has_search and _("Clear") or nil,
            btn_id = "clear_search",
            btn_cb = has_search and function()
                if hub.on_shelf_clear_search then hub.on_shelf_clear_search() end
            end or nil,
        })
        return
    end

    local items = sortedItems(raw_items, shelf.sort)
    local view_mode = shelf.view_mode or "grid"
    local has_more = (tonumber(shelf.page) or 1) < (tonumber(shelf.total_pages) or 1)
    local footer_h = has_more and Theme.s(54) or Theme.s(12)
    local pad_x = m.pad
    local inner_w = w - pad_x * 2 - Theme.s(12)
    local content_x = x + pad_x
    local skey = hub:scrollKey()
    local cur_scroll = hub:getScroll(skey)
    local max_scroll, snapped_scroll

    if view_mode == "list" then
        local row_h = Theme.s(98)
        max_scroll, snapped_scroll = Scroll.list(hub, bb, items, content_x, y, inner_w, h, cur_scroll, row_h, 0, function(book, ry, _scrollable, idx, count)
            local title = book.title or book.book_title or _("Untitled")
            local author = book.author or ""
            local pages = tonumber(book.pages)
            local cover_path = hub.get_cover_fn and hub.get_cover_fn(book) or nil
            local status_lbl = hub.status_label_fn and hub.status_label_fn(book.status) or ""
            local pct = hub.get_progress_fn and hub.get_progress_fn(book) or nil

            local cw, ch = m.thumb_w, m.thumb_h
            Canvas.cover(bb, cover_path, nil, title, content_x, ry + math.floor((row_h - ch) / 2), cw, ch, pal, { radius = Theme.s(4) })

            local right_w = Theme.s(92)
            local rx = content_x + inner_w - right_w
            local right_top
            if pct ~= nil then
                right_top = tostring(math.floor(pct * 100 + 0.5)) .. "%"
            elseif book.status == "read" then
                right_top = "✓ " .. _("Read")
            else
                right_top = status_lbl
            end
            if right_top ~= "" then
                local rw = Canvas.textSize(right_top, Theme.face("tiny"), right_w, true).w
                Canvas.vcenterText(bb, right_top, rx + math.max(0, right_w - rw), ry + Theme.s(18), right_w, Theme.s(20), Theme.face("tiny"), pal.ink, { bold = true })
            end
            if pages and pages > 0 then
                local ptxt = T(_("%1 p."), tostring(math.floor(pages)))
                local pw = Canvas.textSize(ptxt, Theme.face("tiny"), right_w, false).w
                Canvas.vcenterText(bb, ptxt, rx + math.max(0, right_w - pw), ry + Theme.s(42), right_w, Theme.s(20), Theme.face("tiny"), pal.muted)
            end
            if book.rating and tonumber(book.rating) > 0 then
                local stxt = Canvas.starsText(book.rating)
                local sw = Canvas.textSize(stxt, Theme.face("tiny"), right_w, false).w
                Canvas.vcenterText(bb, stxt, rx + math.max(0, right_w - sw), ry + Theme.s(64), right_w, Theme.s(18), Theme.face("tiny"), pal.star)
            end

            local tx = content_x + cw + m.gap_md
            local tw = math.max(Theme.s(80), rx - tx - m.gap_sm)
            local ty = ry + Theme.s(12)
            ty = ty + Canvas.textBox(bb, title, tx, ty, tw, 2, Theme.s(22), Theme.face("heading"), pal.ink, { bold = true })
            if author ~= "" then
                Canvas.vcenterText(bb, author, tx, ty + Theme.s(2), tw, Theme.s(18), Theme.face("small"), pal.muted)
                ty = ty + Theme.s(22)
            end
            if pct ~= nil then
                Canvas.progressBar(bb, tx, math.min(ry + row_h - Theme.s(14), ty + Theme.s(4)), tw, Theme.s(5), pct, pal.track, pal.fill)
            end

            if idx < count then
                Canvas.divider(bb, content_x, ry + row_h - 1, inner_w, pal.soft, 1)
            end
            Canvas.hit(hub, content_x, ry, inner_w, row_h, function()
                if hub.on_shelf_book_tap then hub.on_shelf_book_tap(book) end
            end, "book:" .. tostring(book.edition_id or idx), {
                on_hold = function()
                    if hub.on_shelf_book_hold then hub.on_shelf_book_hold(book) end
                end,
            })
        end, { footer_h = footer_h })
    else
        local cols = 3
        local gap = Theme.s(12)
        local cell_w = math.floor((inner_w - gap * (cols - 1)) / cols)
        local cover_h = math.floor(cell_w * 1.48)
        local title_h = Theme.s(40)
        local cell_h = cover_h + Theme.s(6) + title_h
        max_scroll, snapped_scroll = Scroll.grid(hub, bb, items, content_x, y, inner_w, h, cur_scroll, cols, cell_h, gap, function(book, cx, cy, cw)
            local title = book.title or book.book_title or _("Untitled")
            local cover_path = hub.get_cover_fn and hub.get_cover_fn(book) or nil
            local pct = hub.get_progress_fn and hub.get_progress_fn(book) or nil
            local pages = tonumber(book.pages)

            Canvas.cover(bb, cover_path, nil, title, cx, cy, cw, cover_h, pal, { radius = Theme.s(6) })

            if pct ~= nil then
                drawCornerBadge(bb, cx, cy + Theme.s(5), tostring(math.floor(pct * 100 + 0.5)) .. "%", nil, pal, true, cx + cw)
                Canvas.progressBar(bb, cx + 2, cy + cover_h - Theme.s(6), cw - 4, Theme.s(4), pct, pal.track, pal.fill)
            elseif book.status == "read" then
                drawCornerBadge(bb, cx, cy + Theme.s(5), nil, "check", pal, true, cx + cw)
            elseif book.status == "want_to_read" then
                drawCornerBadge(bb, cx, cy + Theme.s(5), nil, "clock", pal, true, cx + cw)
            end

            if pages and pages > 0 then
                local page_badge_offset = pct ~= nil and Theme.s(34) or Theme.s(28)
                drawCornerBadge(bb, cx, cy + cover_h - page_badge_offset, T(_("%1 p."), tostring(math.floor(pages))), nil, pal, false, cx + cw)
            end

            Canvas.textBox(bb, title, cx, cy + cover_h + Theme.s(5), cw, 2, Theme.s(18), Theme.face("tiny"), pal.ink, { bold = true, align = "center" })

            Canvas.hit(hub, cx, cy, cw, cell_h, function()
                if hub.on_shelf_book_tap then hub.on_shelf_book_tap(book) end
            end, "book:" .. tostring(book.edition_id or title), {
                on_hold = function()
                    if hub.on_shelf_book_hold then hub.on_shelf_book_hold(book) end
                end,
            })
        end, { footer_h = footer_h })
    end

    hub.max_scroll = max_scroll
    hub:setScroll(skey, snapped_scroll)
    Scroll.setBounds(hub, x, y, w, h, hub.scroll_step)
    Scroll.drawScrollbar(hub, bb, max_scroll, snapped_scroll, pal)

    if has_more and snapped_scroll >= max_scroll then
        local fy = y + h - Theme.s(42)
        local lbl = shelf.loading_more and _("Loading more…") or _("Load more")
        local bw = Theme.s(160)
        local bx = x + math.floor((w - bw) / 2)
        Canvas.pill(bb, bx, fy, bw, Theme.s(34), lbl, { active = false, pal = pal, face = Theme.face("tiny") })
        if not shelf.loading_more then
            Canvas.hit(hub, bx, fy, bw, Theme.s(34), function()
                if hub.on_shelf_load_more then hub.on_shelf_load_more() end
            end, "shelf:load_more")
        end
    end
end

function Pages.drawSearch(hub, bb, x, y, w, h, pal, m)
    local search = hub.search or {}
    local pad = m.pad
    local bar_h = Theme.s(46)
    local bar_y = y + m.gap_sm
    local bar_w = w - pad * 2
    local query = search.query or ""
    local prompt_text = query ~= "" and query or _("Title or ISBN")

    Canvas.pill(bb, x + pad, bar_y, bar_w, bar_h, prompt_text, {
        active = false,
        pal = pal,
        icon = "search",
        fg = query ~= "" and pal.ink or pal.muted,
        border = pal.border,
        face = Theme.face("body"),
        bold = query ~= "",
    })
    Canvas.hit(hub, x + pad, bar_y, bar_w, bar_h, function()
        if hub.on_search_prompt then hub.on_search_prompt() end
    end, "search:prompt")

    local list_y = bar_y + bar_h + m.gap_md
    local list_h = math.max(Theme.s(80), y + h - list_y)
    local items = search.items or {}

    if search.offline and #items == 0 then
        hub.max_scroll = 0
        Scroll.drawScrollbar(hub, bb, 0, 0, pal)
        drawCenteredState(hub, bb, x, list_y, w, list_h, pal, m, {
            icon = "search",
            title = _("Offline"),
            subtitle = _("Connect to the internet to search books on Skoob."),
            btn_label = _("Search again"),
            btn_id = "search:retry",
            btn_cb = function()
                if hub.on_search_prompt then hub.on_search_prompt() end
            end,
        })
        return
    end

    if #items == 0 then
        hub.max_scroll = 0
        Scroll.drawScrollbar(hub, bb, 0, 0, pal)
        drawCenteredState(hub, bb, x, list_y, w, list_h, pal, m, {
            icon = "search",
            title = query ~= "" and _("No books found on Skoob.") or _("Search book on Skoob"),
            subtitle = search.can_link and _("Find the matching edition to link your open book.") or _("Search by title or ISBN to browse details and ratings."),
            btn_label = _("Search"),
            btn_id = "search:empty_btn",
            btn_cb = function()
                if hub.on_search_prompt then hub.on_search_prompt() end
            end,
        })
        return
    end

    local card_h = Theme.s(110)
    local gap = Theme.s(10)
    local inner_w = w - pad * 2 - Theme.s(12)
    local skey = hub:scrollKey()
    local cur_scroll = hub:getScroll(skey)
    local max_scroll, snapped_scroll = Scroll.list(hub, bb, items, x + pad, list_y, inner_w, list_h, cur_scroll, card_h, gap, function(book, ry, _scrollable, idx)
        local title = book.title or book.book_title or _("Untitled")
        local author = book.author or ""
        local cover_path = hub.get_cover_fn and hub.get_cover_fn(book) or nil

        Canvas.box(bb, x + pad, ry, inner_w, card_h, {
            background = pal.bg,
            border_color = pal.border,
            border_size = 1,
            radius = m.radius,
        })
        local cw, ch = m.thumb_w, m.thumb_h
        Canvas.cover(bb, cover_path, nil, title, x + pad + m.gap_sm, ry + math.floor((card_h - ch) / 2), cw, ch, pal, { radius = Theme.s(4) })

        local btn_w = Theme.s(92)
        local btn_h = Theme.s(38)
        local bx = x + pad + inner_w - m.gap_sm - btn_w
        local by = ry + math.floor((card_h - btn_h) / 2)
        local act_lbl = search.can_link and _("Link") or _("View")
        Canvas.pill(bb, bx, by, btn_w, btn_h, act_lbl, {
            active = search.can_link == true,
            pal = pal,
            face = Theme.face("small"),
        })
        Canvas.hit(hub, bx, by, btn_w, btn_h, function()
            if search.can_link and hub.on_search_link then
                hub.on_search_link(book)
            elseif hub.on_search_select then
                hub.on_search_select(book)
            end
        end, "search:act:" .. tostring(book.edition_id or idx))

        local tx = x + pad + m.gap_sm + cw + m.gap_md
        local tw = math.max(Theme.s(80), bx - tx - m.gap_sm)
        local ty = ry + Theme.s(14)
        ty = ty + Canvas.textBox(bb, title, tx, ty, tw, 2, Theme.s(21), Theme.face("body"), pal.ink, { bold = true })
        if author ~= "" then
            Canvas.vcenterText(bb, author, tx, ty + Theme.s(2), tw, Theme.s(18), Theme.face("small"), pal.muted)
            ty = ty + Theme.s(20)
        end
        local meta = {}
        local pages = tonumber(book.pages)
        if pages and pages > 0 then meta[#meta + 1] = T(_("%1 p."), tostring(math.floor(pages))) end
        if book.year and tostring(book.year) ~= "" then meta[#meta + 1] = tostring(book.year) end
        if #meta > 0 then
            Canvas.vcenterText(bb, table.concat(meta, " • "), tx, ty + Theme.s(2), tw, Theme.s(18), Theme.face("tiny"), pal.muted)
        end

        Canvas.hit(hub, x + pad, ry, bx - (x + pad), card_h, function()
            if hub.on_search_select then hub.on_search_select(book) end
        end, "search:item:" .. tostring(book.edition_id or idx))
    end)

    hub.max_scroll = max_scroll
    hub:setScroll(skey, snapped_scroll)
    Scroll.setBounds(hub, x, list_y, w, list_h, hub.scroll_step)
    Scroll.drawScrollbar(hub, bb, max_scroll, snapped_scroll, pal)
end

local function drawMonthlyChart(bb, items, x, y, w, h, pal, m)
    Canvas.box(bb, x, y, w, h, {
        background = pal.bg,
        border_color = pal.border,
        border_size = 1,
        radius = m.radius,
    })
    local max_count = 0
    for _i, entry in ipairs(items) do
        local c = tonumber(entry.count) or 0
        if c > max_count then max_count = c end
    end
    local n = #items
    if n == 0 then return end
    local inner_w = w - m.pad * 2
    local gap = Theme.s(4)
    local col_w = math.max(Theme.s(14), math.floor((inner_w - gap * (n - 1)) / n))
    local bar_w = math.max(Theme.s(8), math.floor(col_w * 0.68))
    local max_bar_h = math.max(Theme.s(36), h - Theme.s(54))
    local base_y = y + h - Theme.s(28)

    for idx, entry in ipairs(items) do
        local c = tonumber(entry.count) or 0
        local cx = x + m.pad + (idx - 1) * (col_w + gap)
        local bx = cx + math.floor((col_w - bar_w) / 2)
        local bar_h = (max_count > 0 and c > 0) and math.max(Theme.s(8), math.floor((c / max_count) * max_bar_h)) or Theme.s(4)
        local by = base_y - bar_h
        Canvas.roundedRect(bb, bx, by, bar_w, bar_h, c > 0 and pal.chart_bar or pal.chart_empty, Theme.s(3))
        if c > 0 then
            Canvas.centerText(bb, tostring(c), cx, by - Theme.s(18), col_w, Theme.s(18), Theme.face("tiny"), pal.ink, { bold = true })
        end
        local lbl = tostring(entry.title or ""):sub(1, 3)
        Canvas.centerText(bb, lbl, cx, base_y + Theme.s(4), col_w, Theme.s(20), Theme.face("tiny"), pal.muted)
    end
end

function Pages.drawProfile(hub, bb, x, y, w, h, pal, m)
    local user = hub.user or {}
    local stats = hub.stats
    local pad = m.pad
    local inner_w = w - pad * 2 - Theme.s(12)
    local px = x + pad

    local total_h = Theme.s(106) + m.gap_md + Theme.s(154) + m.gap_md + Theme.s(84) + m.gap_md
    if stats and stats.reading_rhythm and stats.reading_rhythm ~= "" then
        total_h = total_h + Theme.s(44) + m.gap_md
    end
    if stats and type(stats.month_reads) == "table" and #stats.month_reads > 0 then
        total_h = total_h + Theme.s(26) + m.gap_xs + m.chart_h + m.gap_lg
    end
    total_h = total_h + Theme.s(24)

    local skey = hub:scrollKey()
    local info = Scroll.compute(total_h, h, Theme.s(64))
    local cur_scroll = Scroll.snap(hub:getScroll(skey), 1, info.max_scroll)
    hub.max_scroll = info.max_scroll
    hub.scroll_step = Theme.s(64)
    hub.scroll_page_step = math.max(Theme.s(160), h - Theme.s(80))
    hub:setScroll(skey, cur_scroll)
    Scroll.setBounds(hub, x, y, w, h, Theme.s(64))

    local cy = y + m.gap_sm - cur_scroll

    local user_h = Theme.s(98)
    if cy + user_h > y and cy < y + h then
        Canvas.box(bb, px, cy, inner_w, user_h, { background = pal.bg, border_color = pal.border, border_size = 1, radius = m.radius })
        local av_sz = m.avatar_sz
        local display_name = user.name or user.username or _("Connected")
        Canvas.avatar(bb, hub.avatar_path, display_name, px + m.gap_md, cy + math.floor((user_h - av_sz) / 2), av_sz, pal)
        local tx = px + m.gap_md + av_sz + m.gap_md
        local tw = math.max(Theme.s(80), px + inner_w - tx - m.gap_md)
        Canvas.vcenterText(bb, display_name, tx, cy + Theme.s(14), tw, Theme.s(26), Theme.face("heading"), pal.ink, { bold = true })
        if user.username and user.username ~= "" then
            Canvas.vcenterText(bb, "@" .. tostring(user.username), tx, cy + Theme.s(40), tw, Theme.s(20), Theme.face("small"), pal.muted)
        end
        if type(user.bio) == "string" and user.bio ~= "" then
            Canvas.vcenterText(bb, user.bio, tx, cy + Theme.s(62), tw, Theme.s(20), Theme.face("tiny"), pal.muted)
        end
    end
    cy = cy + user_h + m.gap_md

    local goal_h = Theme.s(148)
    if cy + goal_h > y and cy < y + h then
        Canvas.box(bb, px, cy, inner_w, goal_h, { background = pal.bg, border_color = pal.border_strong, border_size = 2, radius = m.radius })
        local year = (stats and stats.year) or os.date("%Y")
        Canvas.vcenterText(bb, _("Annual Reading Goal") .. " • " .. tostring(year), px + m.pad, cy + Theme.s(10), inner_w - m.pad * 2, Theme.s(24), Theme.face("small"), pal.ink, { bold = true })

        if stats and stats.goal_pct ~= nil then
            local pct = math.max(0, math.min(1, (tonumber(stats.goal_pct) or 0) / 100))
            local pct_str = tostring(math.floor((tonumber(stats.goal_pct) or 0) + 0.5)) .. "%"
            Canvas.vcenterText(bb, pct_str, px + m.pad, cy + Theme.s(40), Theme.s(100), Theme.s(42), Theme.face("title"), pal.is_color and pal.accent or pal.ink, { bold = true })
            local rtx = px + m.pad + Theme.s(96)
            local rtw = math.max(Theme.s(80), px + inner_w - rtx - m.pad)
            Canvas.vcenterText(bb, tostring(stats.goal_books or ""), rtx, cy + Theme.s(40), rtw, Theme.s(22), Theme.face("small"), pal.ink, { bold = true })
            local pages_line = (stats.goal_read_pages and stats.goal_total_pages)
                and (tostring(stats.goal_read_pages) .. " / " .. tostring(stats.goal_total_pages))
                or tostring(stats.goal_read_pages or "")
            Canvas.vcenterText(bb, pages_line, rtx, cy + Theme.s(62), rtw, Theme.s(20), Theme.face("tiny"), pal.muted)
            Canvas.progressBar(bb, px + m.pad, cy + Theme.s(92), inner_w - m.pad * 2, m.bar_h_lg, pct, pal.track, pal.fill)
            local pace = {}
            if stats.goal_current_pace then pace[#pace + 1] = tostring(stats.goal_current_pace) end
            if stats.goal_ideal_pace then pace[#pace + 1] = tostring(stats.goal_ideal_pace) end
            if #pace > 0 then
                Canvas.vcenterText(bb, table.concat(pace, "  •  "), px + m.pad, cy + Theme.s(112), inner_w - m.pad * 2, Theme.s(22), Theme.face("tiny"), pal.muted)
            end
        else
            local msg = hub.profile_offline and _("Offline. Connect to load reading stats.") or _("No goal data available yet.")
            Canvas.vcenterText(bb, msg, px + m.pad, cy + Theme.s(58), inner_w - m.pad * 2, Theme.s(28), Theme.face("small"), pal.muted)
            if hub.profile_offline and hub.on_profile_refresh then
                local bw = Theme.s(140)
                Canvas.pill(bb, px + m.pad, cy + Theme.s(96), bw, Theme.s(36), _("Try again"), { active = true, pal = pal, face = Theme.face("tiny") })
                Canvas.hit(hub, px + m.pad, cy + Theme.s(96), bw, Theme.s(36), function()
                    hub.on_profile_refresh()
                end, "retry")
            end
        end
    end
    cy = cy + goal_h + m.gap_md

    local metrics_h = Theme.s(78)
    if cy + metrics_h > y and cy < y + h then
        Canvas.box(bb, px, cy, inner_w, metrics_h, { background = pal.bg, border_color = pal.border, border_size = 1, radius = m.radius })
        local col_w = math.floor(inner_w / 3)
        local cols = {
            { lbl = _("Pagemeter"), val = (stats and stats.pages_read) or "—" },
            { lbl = _("Daily streak"), val = (stats and stats.streak) and T(_("%1 d"), tostring(stats.streak)) or "—" },
            { lbl = _("Avg. rating"), val = (stats and stats.average_rating) and (tostring(stats.average_rating) .. " ★") or "—" },
        }
        for i, col in ipairs(cols) do
            local cx = px + (i - 1) * col_w
            Canvas.centerText(bb, tostring(col.val), cx + 4, cy + Theme.s(12), col_w - 8, Theme.s(30), Theme.face("heading"), pal.ink, { bold = true })
            Canvas.centerText(bb, col.lbl, cx + 4, cy + Theme.s(44), col_w - 8, Theme.s(22), Theme.face("tiny"), pal.muted)
            if i < 3 then
                Canvas.rect(bb, cx + col_w, cy + Theme.s(16), 1, metrics_h - Theme.s(32), pal.soft)
            end
        end
    end
    cy = cy + metrics_h + m.gap_md

    if stats and stats.reading_rhythm and stats.reading_rhythm ~= "" then
        local rh_h = Theme.s(40)
        if cy + rh_h > y and cy < y + h then
            Canvas.pill(bb, px, cy, inner_w, rh_h, _("Reading rhythm") .. ": " .. tostring(stats.reading_rhythm), {
                active = false,
                pal = pal,
                face = Theme.face("small"),
                radius = m.radius,
            })
        end
        cy = cy + rh_h + m.gap_md
    end

    if stats and type(stats.month_reads) == "table" and #stats.month_reads > 0 then
        if cy + Theme.s(26) > y and cy < y + h then
            Canvas.vcenterText(bb, _("Books read per month"), px, cy, inner_w, Theme.s(26), Theme.face("small"), pal.ink, { bold = true })
        end
        cy = cy + Theme.s(26) + m.gap_xs
        if cy + m.chart_h > y and cy < y + h then
            drawMonthlyChart(bb, stats.month_reads, px, cy, inner_w, m.chart_h, pal, m)
        end
    end

    Scroll.drawScrollbar(hub, bb, info.max_scroll, cur_scroll, pal)
end

function Pages.drawQueue(hub, bb, x, y, w, h, pal, m)
    local outbox = hub.outbox or {}
    local pad = m.pad

    if #outbox == 0 then
        hub.max_scroll = 0
        Scroll.drawScrollbar(hub, bb, 0, 0, pal)
        drawCenteredState(hub, bb, x, y, w, h, pal, m, {
            icon = "check",
            title = _("All synced"),
            subtitle = _("No offline updates waiting to be sent."),
            btn_label = _("Settings"),
            btn_active = false,
            btn_id = "open_settings",
            btn_cb = function()
                if hub.on_open_settings then hub.on_open_settings() end
            end,
        })
        return
    end

    local btn_h = Theme.s(46)
    local top_y = y + m.gap_sm
    Canvas.pill(bb, x + pad, top_y, w - pad * 2, btn_h, T(_("Send queue (%1)"), tostring(#outbox)), {
        active = true,
        pal = pal,
        icon = "sync",
        face = Theme.face("body"),
    })
    Canvas.hit(hub, x + pad, top_y, w - pad * 2, btn_h, function()
        if hub.on_queue_flush then hub.on_queue_flush() end
    end, "queue:flush")

    local list_y = top_y + btn_h + m.gap_md
    local list_h = math.max(Theme.s(80), y + h - list_y)
    local row_h = Theme.s(66)
    local inner_w = w - pad * 2 - Theme.s(12)
    local skey = hub:scrollKey()
    local max_scroll, snapped_scroll = Scroll.list(hub, bb, outbox, x + pad, list_y, inner_w, list_h, hub:getScroll(skey), row_h, 0, function(entry, ry, _scrollable, idx, count)
        local kind = tostring(entry.type or entry.kind or "update")
        local has_text = type(entry.text) == "string" and entry.text ~= ""
        local title = tostring(entry.title or (entry.edition_id and ("#" .. tostring(entry.edition_id))) or kind)
        local sub
        if kind == "progress" then
            if entry.progress_type == "pages" and entry.progress_value ~= nil then
                sub = T(_("p. %1"), tostring(entry.progress_value))
            elseif entry.progress_value ~= nil then
                sub = tostring(entry.progress_value) .. "%"
            else
                sub = tostring(entry.value or entry.progress or "")
            end
            if has_text then
                sub = sub ~= "" and (sub .. " • " .. entry.text) or entry.text
            end
        elseif kind == "rating" and entry.rating ~= nil then
            sub = tostring(entry.rating) .. " ★"
        elseif kind == "status" and entry.status ~= nil then
            sub = hub.status_label_fn and hub.status_label_fn(entry.status) or tostring(entry.status)
        else
            sub = tostring(entry.value or entry.progress or entry.status or entry.text or "")
        end
        local icon = (kind == "rating" and "star") or (kind == "status" and "status") or ((kind == "comment" or has_text) and "comment") or "sync"
        local isz = Theme.s(22)
        Canvas.icon(bb, icon, x + pad, ry + math.floor((row_h - isz) / 2), isz, { pal = pal })
        local tx = x + pad + isz + m.gap_md
        local tw = math.max(Theme.s(80), inner_w - isz - m.gap_md)
        Canvas.vcenterText(bb, title, tx, ry + Theme.s(12), tw, Theme.s(24), Theme.face("body"), pal.ink, { bold = true })
        Canvas.vcenterText(bb, sub ~= "" and sub or kind, tx, ry + Theme.s(36), tw, Theme.s(20), Theme.face("tiny"), pal.muted)
        if idx < count then
            Canvas.divider(bb, x + pad, ry + row_h - 1, inner_w, pal.soft, 1)
        end
    end)

    hub.max_scroll = max_scroll
    hub:setScroll(skey, snapped_scroll)
    Scroll.setBounds(hub, x, list_y, w, list_h, hub.scroll_step)
    Scroll.drawScrollbar(hub, bb, max_scroll, snapped_scroll, pal)
end

function Pages.drawBookDetail(hub, bb, data, x, y, w, h, pal, m)
    data = data or {}
    local book = data.book or {}
    local details = data.details or {}
    local options = data.options or {}
    local pad = m.pad
    local inner_w = w - pad * 2 - Theme.s(12)
    local px = x + pad

    local title = details.title or book.title or book.book_title or _("Untitled")
    local author = details.author or book.author or ""
    local publisher = details.publisher or options.publisher_name or options.publisher or book.publisher
    local pages = tonumber(details.pages or options.pages or book.pages)
    local year = details.year or options.year or book.year
    local isbn = details.isbn13 or details.isbn10
    local status = data.status or options.status or book.status
    local rating = tonumber(data.rating or options.rating or book.rating) or 0
    local synopsis = stripHtml(details.about or "")
    local is_long = #synopsis > SYNOPSIS_SHORT
    local shown_syn = (not data.expanded and is_long) and (Canvas.fixUtf8(synopsis:sub(1, SYNOPSIS_SHORT), "") .. "…") or synopsis
    local syn_lines = synopsis ~= "" and Canvas.wrapLines(shown_syn, inner_w, Theme.face("small"), data.expanded and 20 or 5) or {}
    local history = type(data.history) == "table" and data.history or {}
    data.revealed_spoilers = data.revealed_spoilers or {}

    local primary_exists = (data.can_link and hub.on_detail_link) or (data.is_linked and hub.on_detail_sync)
    local total_h = m.detail_cover_h + m.gap_md + Theme.s(44) + m.gap_md
    if primary_exists then total_h = total_h + Theme.s(46) + m.gap_md end
    if #syn_lines > 0 then
        total_h = total_h + Theme.s(26) + (#syn_lines * Theme.s(21)) + (is_long and Theme.s(36) or 0) + m.gap_md
    end
    total_h = total_h + Theme.s(26) + math.max(1, #history) * Theme.s(74) + m.gap_lg

    local skey = hub:scrollKey()
    local info = Scroll.compute(total_h, h, Theme.s(64))
    local cur_scroll = Scroll.snap(hub:getScroll(skey), 1, info.max_scroll)
    hub.max_scroll = info.max_scroll
    hub.scroll_step = Theme.s(64)
    hub.scroll_page_step = math.max(Theme.s(160), h - Theme.s(80))
    hub:setScroll(skey, cur_scroll)
    Scroll.setBounds(hub, x, y, w, h, Theme.s(64))

    local cy = y + m.gap_sm - cur_scroll

    if cy + m.detail_cover_h > y and cy < y + h then
        local cw, ch = m.detail_cover_w, m.detail_cover_h
        Canvas.cover(bb, data.cover_path, data.cover_image, title, px, cy, cw, ch, pal, { radius = Theme.s(6) })
        local tx = px + cw + m.gap_md
        local tw = math.max(Theme.s(80), px + inner_w - tx)
        local ty = cy
        ty = ty + Canvas.textBox(bb, title, tx, ty, tw, 2, Theme.s(24), Theme.face("heading"), pal.ink, { bold = true })
        if author ~= "" then
            Canvas.vcenterText(bb, author, tx, ty + Theme.s(2), tw, Theme.s(20), Theme.face("small"), pal.muted)
            ty = ty + Theme.s(22)
        end
        local meta = {}
        if pages and pages > 0 then meta[#meta + 1] = T(_("%1 pages"), tostring(math.floor(pages))) end
        if year and tostring(year) ~= "" then meta[#meta + 1] = tostring(year) end
        if #meta > 0 then
            Canvas.vcenterText(bb, table.concat(meta, " • "), tx, ty + Theme.s(2), tw, Theme.s(18), Theme.face("tiny"), pal.muted)
            ty = ty + Theme.s(20)
        end
        if publisher and tostring(publisher) ~= "" then
            Canvas.vcenterText(bb, T(_("Publisher: %1"), tostring(publisher)), tx, ty, tw, Theme.s(18), Theme.face("tiny"), pal.muted)
            ty = ty + Theme.s(18)
        end
        if isbn and tostring(isbn) ~= "" then
            Canvas.vcenterText(bb, T(_("ISBN: %1"), tostring(isbn)), tx, ty, tw, Theme.s(18), Theme.face("tiny"), pal.muted)
            ty = ty + Theme.s(18)
        end
        if status and status ~= "" and status ~= "none" then
            local lbl = hub.status_label_fn and hub.status_label_fn(status) or status
            local bw = math.min(tw, Canvas.pillWidth(lbl, { face = Theme.face("tiny"), bold = true }))
            local st = Theme.statusStyle(status, pal)
            Canvas.pill(bb, tx, ty + Theme.s(4), bw, Theme.s(22), lbl, {
                pal = pal,
                bg = st.bg,
                fg = st.fg,
                border = st.border,
                face = Theme.face("tiny"),
                radius = Theme.s(11),
            })
            ty = ty + Theme.s(30)
        end
        if rating > 0 then
            Canvas.vcenterText(bb, Canvas.starsText(rating), tx, ty, tw, Theme.s(20), Theme.face("small"), pal.star)
            ty = ty + Theme.s(22)
        end
        if data.progress_pct ~= nil then
            Canvas.progressBar(bb, tx, ty + Theme.s(2), tw, m.bar_h, data.progress_pct, pal.track, pal.fill)
            if data.progress_text then
                Canvas.vcenterText(bb, data.progress_text, tx, ty + m.bar_h + Theme.s(4), tw, Theme.s(18), Theme.face("tiny"), pal.muted)
            end
        end
    end
    cy = cy + m.detail_cover_h + m.gap_md

    local act_row = {
        { id = "detail:status", label = _("Status"), icon = "status", cb = hub.on_detail_status },
        { id = "detail:rate", label = _("Rate"), icon = "star", cb = hub.on_detail_rate },
    }
    if data.is_linked then
        act_row[#act_row + 1] = { id = "detail:comment", label = _("Comment"), icon = "comment", cb = hub.on_detail_comment }
    end
    local ah = Theme.s(42)
    if cy + ah > y and cy < y + h then
        local gap = m.gap_sm
        local aw = math.floor((inner_w - gap * (#act_row - 1)) / #act_row)
        for i, act in ipairs(act_row) do
            local ax = px + (i - 1) * (aw + gap)
            Canvas.pill(bb, ax, cy, aw, ah, act.label, { active = false, pal = pal, icon = act.icon, face = Theme.face("small") })
            Canvas.hit(hub, ax, cy, aw, ah, function()
                if act.cb then act.cb(book) end
            end, act.id)
        end
    end
    cy = cy + ah + m.gap_sm

    if primary_exists then
        local ph = Theme.s(46)
        if cy + ph > y and cy < y + h then
            local ptxt = data.is_linked and _("Sync now") or _("Link this edition")
            local picon = data.is_linked and "sync" or "link"
            Canvas.pill(bb, px, cy, inner_w, ph, ptxt, { active = true, pal = pal, icon = picon, face = Theme.face("body") })
            Canvas.hit(hub, px, cy, inner_w, ph, function()
                if data.is_linked and hub.on_detail_sync then
                    hub.on_detail_sync(book)
                elseif data.can_link and hub.on_detail_link then
                    hub.on_detail_link(details.edition_id and details or book)
                end
            end, "detail:primary")
        end
        cy = cy + ph + m.gap_md
    else
        cy = cy + m.gap_xs
    end

    if #syn_lines > 0 then
        if cy + Theme.s(26) > y and cy < y + h then
            Canvas.vcenterText(bb, _("Synopsis"), px, cy, inner_w, Theme.s(26), Theme.face("small"), pal.ink, { bold = true })
        end
        cy = cy + Theme.s(26)
        for _i, line in ipairs(syn_lines) do
            if cy + Theme.s(21) > y and cy < y + h then
                Canvas.vcenterText(bb, line, px, cy, inner_w, Theme.s(21), Theme.face("small"), pal.ink)
            end
            cy = cy + Theme.s(21)
        end
        if is_long then
            local th = Theme.s(30)
            if cy + th > y and cy < y + h then
                local tw = Theme.s(120)
                Canvas.pill(bb, px, cy + Theme.s(4), tw, th, data.expanded and _("Show less") or _("Show more"), { active = false, pal = pal, face = Theme.face("tiny") })
                Canvas.hit(hub, px, cy + Theme.s(4), tw, th, function()
                    data.expanded = not data.expanded
                    hub:refresh()
                end, "detail:synopsis_toggle")
            end
            cy = cy + th + Theme.s(6)
        end
        cy = cy + m.gap_md
    end

    if cy + Theme.s(26) > y and cy < y + h then
        Canvas.vcenterText(bb, _("Recent history"), px, cy, inner_w, Theme.s(26), Theme.face("small"), pal.ink, { bold = true })
    end
    cy = cy + Theme.s(26) + m.gap_xs

    if #history == 0 then
        if cy + Theme.s(28) > y and cy < y + h then
            Canvas.vcenterText(bb, _("No reading updates yet."), px, cy, inner_w, Theme.s(28), Theme.face("small"), pal.muted)
        end
    else
        for idx, entry in ipairs(history) do
            local eh = Theme.s(68)
            if cy + eh > y and cy < y + h then
                Canvas.box(bb, px, cy, inner_w, eh, { background = pal.bg, border_color = pal.border, border_size = 1, radius = m.radius })
                local hinfo = type(entry.history) == "table" and entry.history or {}
                local parts = {}
                if entry.date and tostring(entry.date) ~= "" then parts[#parts + 1] = tostring(entry.date) end
                if hinfo.pages_count and tostring(hinfo.pages_count) ~= "" then
                    parts[#parts + 1] = tostring(hinfo.pages_count)
                elseif hinfo.progress ~= nil then
                    parts[#parts + 1] = tostring(hinfo.progress) .. "%"
                end
                Canvas.vcenterText(bb, table.concat(parts, " • "), px + m.gap_sm, cy + Theme.s(6), inner_w - m.gap_sm * 2, Theme.s(20), Theme.face("tiny"), pal.ink, { bold = true })

                local body = type(entry.text) == "string" and entry.text or ""
                if body ~= "" then
                    local masked = entry.is_spoiler and not data.revealed_spoilers[idx]
                    local shown = masked and ("⚠ " .. _("Spoiler — tap to reveal")) or body
                    Canvas.textBox(bb, shown, px + m.gap_sm, cy + Theme.s(28), inner_w - m.gap_sm * 2, 2, Theme.s(18), Theme.face("tiny"), masked and pal.ink or pal.muted)
                    if entry.is_spoiler then
                        Canvas.hit(hub, px, cy, inner_w, eh, function()
                            data.revealed_spoilers[idx] = not data.revealed_spoilers[idx]
                            hub:refresh()
                        end, "spoiler:" .. tostring(idx))
                    end
                end
            end
            cy = cy + eh + m.gap_sm
        end
    end

    Scroll.drawScrollbar(hub, bb, info.max_scroll, cur_scroll, pal)
end

function Pages.drawSettings(hub, bb, data, x, y, w, h, pal, m)
    local rows = (data and data.rows) or hub.settings_rows or {}
    local pad = m.pad
    local inner_w = w - pad * 2 - Theme.s(12)
    local row_h = Theme.s(60)
    local skey = hub:scrollKey()

    local max_scroll, snapped_scroll = Scroll.list(hub, bb, rows, x + pad, y, inner_w, h, hub:getScroll(skey), row_h, 0, function(row, ry, _scrollable, idx, count)
        local right_w = Theme.s(110)
        local tw = math.max(Theme.s(100), inner_w - right_w - m.gap_sm)
        Canvas.vcenterText(bb, row.label or "", x + pad, ry, tw, row_h, Theme.face("body"), pal.ink, { bold = row.kind == "action" and row.danger == true })

        if row.kind == "toggle" then
            local sw_w = Theme.s(54)
            local sw_h = Theme.s(28)
            Canvas.toggleSwitch(bb, x + pad + inner_w - sw_w, ry + math.floor((row_h - sw_h) / 2), sw_w, sw_h, row.value_bool == true, pal)
        elseif row.value_label and row.value_label ~= "" then
            local vw = Canvas.textSize(row.value_label, Theme.face("small"), right_w, false).w
            Canvas.vcenterText(bb, row.value_label, x + pad + inner_w - math.min(right_w, vw), ry, right_w, row_h, Theme.face("small"), pal.muted)
        end

        if idx < count then
            Canvas.divider(bb, x + pad, ry + row_h - 1, inner_w, pal.soft, 1)
        end
        Canvas.hit(hub, x + pad, ry, inner_w, row_h, function()
            if row.on_tap then row.on_tap() end
        end, "setting:" .. tostring(row.key or idx))
    end)

    hub.max_scroll = max_scroll
    hub:setScroll(skey, snapped_scroll)
    Scroll.setBounds(hub, x, y, w, h, hub.scroll_step)
    Scroll.drawScrollbar(hub, bb, max_scroll, snapped_scroll, pal)
end

return Pages
