local Canvas = require("skoob_canvas")
local I18n = require("skoob_i18n")
local Quotes = require("skoob_quotes")
local Scroll = require("skoob_scroll")
local Stats = require("skoob_stats")
local Theme = require("skoob_theme")

local _ = I18n._
local T = I18n.T

local Pages = {}

local SYNOPSIS_SHORT = 240

local function stripHtml(text)
    if type(text) ~= "string" then
        return ""
    end
    local clean = text:gsub("<br%s*/?>", "\n")
        :gsub("</p%s*>", "\n\n")
        :gsub("<[^>]+>", "")
    clean = clean:gsub("&nbsp;", " ")
        :gsub("&quot;", '"')
        :gsub("&#39;", "'")
        :gsub("&lt;", "<")
        :gsub("&gt;", ">")
        :gsub("&amp;", "&")
    clean = clean:gsub("[ \t]+", " "):gsub("\n%s+", "\n"):gsub("^%s+", ""):gsub("%s+$", "")
    return clean
end

local function extractSynopsis(details)
    if type(details) ~= "table" then
        return ""
    end
    local about = details.about
    if type(about) == "string" then
        return stripHtml(about)
    elseif type(about) == "table" and type(about.description) == "string" then
        local syn = stripHtml(about.description)
        if syn ~= "" then
            return syn
        end
    end
    if type(details.description) == "string" then
        local syn = stripHtml(details.description)
        if syn ~= "" then
            return syn
        end
    end
    if type(details.synopsis) == "string" then
        return stripHtml(details.synopsis)
    end
    return ""
end

local function formatEstimatedReadingTime(pages)
    local p = tonumber(pages)
    if not p or p <= 0 then
        return nil
    end
    local total_minutes = math.floor(p * 60 / 40 + 0.5)
    local hours = math.floor(total_minutes / 60)
    local minutes = total_minutes % 60
    if hours > 0 and minutes > 0 then
        return T(_("~%1h %2m"), tostring(hours), tostring(minutes))
    elseif hours > 0 then
        return T(_("~%1h"), tostring(hours))
    end
    return T(_("~%1m"), tostring(math.max(1, minutes)))
end

local function looksLikeDate(text)
    if type(text) ~= "string" then
        return false
    end
    local trimmed = text:gsub("^%s+", ""):gsub("%s+$", "")
    return trimmed:match("^%d%d/%d%d/%d%d%d%d$") ~= nil
        or trimmed:match("^%d%d%d%d%-%d%d%-%d%d$") ~= nil
end

local function extractAboutItem(details, target_type)
    local about = type(details) == "table" and type(details.about) == "table" and details.about or nil
    if not about or type(about.items) ~= "table" then
        return nil
    end
    for _i, item in ipairs(about.items) do
        if type(item) == "table" and tostring(item.type or ""):lower() == target_type then
            local raw = (type(item.value) == "string" and item.value:gsub("^%s+", ""):gsub("%s+$", "") ~= "") and item.value or item.label
            if type(raw) == "string" or type(raw) == "number" then
                local cleaned = tostring(raw):gsub("^%s+", ""):gsub("%s+$", "")
                if cleaned ~= "" then
                    return cleaned
                end
            end
        end
    end
    return nil
end

local function extractReadingTime(details, options, pages)
    local about = type(details) == "table" and type(details.about) == "table" and details.about or nil
    if about and type(about.items) == "table" then
        for _i, item in ipairs(about.items) do
            if type(item) == "table" then
                local lbl = tostring(item.label or item.title or item.key or ""):lower()
                local val = type(item.value) == "string" and item.value:gsub("^%s+", ""):gsub("%s+$", "") or ""
                if val ~= "" and not looksLikeDate(val)
                    and (lbl:find("tempo", 1, true) or lbl:find("estim", 1, true) or lbl:find("dura", 1, true) or lbl:find("reading", 1, true) or lbl:find("time", 1, true)) then
                    return { value = val, estimated = false }
                end
            end
        end
    end
    local typed_rt = extractAboutItem(details, "reading_time")
    if typed_rt and not looksLikeDate(typed_rt) then
        return { value = typed_rt, estimated = false }
    end

    local calc = type(options) == "table" and type(options.calculated_reading_time) == "table"
        and options.calculated_reading_time or nil
    if calc then
        for _i, key in ipairs({ "finish_pages_time_label", "total_time_label", "reading_time_label", "estimated_time" }) do
            local val = type(calc[key]) == "string" and calc[key]:gsub("^%s+", ""):gsub("%s+$", "") or ""
            if val ~= "" and not looksLikeDate(val) then
                return { value = val, estimated = false }
            end
        end
    end

    local est = formatEstimatedReadingTime(pages)
    if est then
        return { value = est, estimated = true }
    end
    return nil
end

local function extractCommunityRating(details)
    local ratings = type(details) == "table" and type(details.ratings) == "table" and details.ratings or nil
    if not ratings then
        return nil
    end
    local avg = tonumber(ratings.average_rating)
    local total = ratings.total_ratings
    local total_label = ""
    if type(total) == "number" and total > 0 then
        total_label = T(_("%1 ratings"), tostring(math.floor(total)))
    elseif type(total) == "string" then
        total_label = total:gsub("^%s+", ""):gsub("%s+$", "")
    end
    local items = {}
    if type(ratings.items) == "table" then
        for _i, item in ipairs(ratings.items) do
            if type(item) == "table" and item.label ~= nil then
                local pct = math.max(0, math.min(100, tonumber(item.percentage) or 0))
                items[#items + 1] = {
                    label = tostring(item.label),
                    percentage = pct,
                }
            end
        end
    end
    if (not avg or avg <= 0) and #items == 0 then
        return nil
    end
    return {
        average = avg,
        total_label = total_label,
        items = items,
    }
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
    hub.max_scroll = 0
    Scroll.drawScrollbar(hub, bb, 0, 0, pal)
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
        bw = math.max(Theme.s(28), Canvas.textSize(text, Theme.face("tiny"), Theme.s(120), true).w + pad_h * 2)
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
    if type(items) ~= "table" then
        return {}
    end
    local copy = {}
    for _i, item in ipairs(items) do
        if type(item) == "table" then
            copy[#copy + 1] = item
        end
    end
    if not sort_key or sort_key == "default" then
        return copy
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
    local inner_w = w - pad_x * 2 - Theme.s(22)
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
            if (tonumber(book.rating) or 0) > 0 then
                local stxt = Canvas.starsText(book.rating)
                local sw = Canvas.textSize(stxt, Theme.face("tiny"), right_w, false).w
                Canvas.vcenterText(bb, stxt, rx + math.max(0, right_w - sw), ry + Theme.s(64), right_w, Theme.s(18), Theme.face("tiny"), pal.star_text or pal.star)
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
    local inner_w = w - pad * 2 - Theme.s(22)
    local skey = hub:scrollKey()
    local cur_scroll = hub:getScroll(skey)
    local act_lbl_global = search.can_link and _("Link") or _("View")
    local btn_w = math.max(Theme.s(106), Canvas.pillWidth(act_lbl_global, { face = Theme.face("small"), bold = true }))
    local max_scroll, snapped_scroll = Scroll.list(hub, bb, items, x + pad, list_y, inner_w, list_h, cur_scroll, card_h, gap, function(book, ry, _scrollable, idx)
        if type(book) ~= "table" then return end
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

        local btn_h = Theme.s(38)
        local bx = x + pad + inner_w - m.gap_sm - btn_w
        local by = ry + math.floor((card_h - btn_h) / 2)
        local act_lbl = act_lbl_global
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
        border_color = pal.soft,
        border_size = 1,
        radius = m.radius,
    })
    local max_count = 0
    local safe_items = {}
    for _i, entry in ipairs(items) do
        if type(entry) == "table" then
            safe_items[#safe_items + 1] = entry
            local c = tonumber(entry.count) or 0
            if c > max_count then max_count = c end
        end
    end
    local n = #safe_items
    if n == 0 then return end
    local inner_w = w - m.pad * 2
    local gap = n > 16 and math.max(1, Theme.s(2)) or Theme.s(4)
    local col_w = math.max(Theme.s(4), math.floor((inner_w - gap * (n - 1)) / n))
    local bar_w = math.max(Theme.s(3), math.floor(col_w * 0.66))
    local max_bar_h = math.max(Theme.s(36), h - Theme.s(54))
    local base_y = y + h - Theme.s(28)

    for idx, entry in ipairs(safe_items) do
        local c = tonumber(entry.count) or 0
        local cx = x + m.pad + (idx - 1) * (col_w + gap)
        local bx = cx + math.floor((col_w - bar_w) / 2)
        local bar_h = (max_count > 0 and c > 0) and math.max(Theme.s(8), math.floor((c / max_count) * max_bar_h)) or Theme.s(3)
        local by = base_y - bar_h
        Canvas.roundedRect(bb, bx, by, bar_w, bar_h, c > 0 and pal.chart_bar or pal.chart_empty, Theme.s(3))
        if c > 0 then
            Canvas.centerText(bb, tostring(c), cx, by - Theme.s(19), col_w, Theme.s(18), Theme.face("tiny"), pal.ink, { bold = true })
        end
        local lbl = Canvas.utf8Sub(tostring(entry.title or ""), 3)
        Canvas.centerText(bb, lbl, cx, base_y + Theme.s(5), col_w, Theme.s(20), Theme.face("tiny"), c > 0 and pal.ink or pal.muted, { bold = c > 0 })
    end
end

function Pages.drawProfile(hub, bb, x, y, w, h, pal, m)
    local user = hub.user or {}
    local stats = hub.stats
    local pad = m.pad
    local inner_w = w - pad * 2 - Theme.s(22)
    local px = x + pad

    local has_secondary = stats and (stats.ratings_count ~= nil or stats.reviews_count ~= nil)
    local genres = {}
    if stats and type(stats.most_read_genres) == "table" then
        for _i, g in ipairs(stats.most_read_genres) do
            if type(g) == "table" then
                genres[#genres + 1] = g
            end
        end
    end
    local has_rhythm = stats and stats.reading_rhythm and stats.reading_rhythm ~= ""
    local has_months = stats and type(stats.month_reads) == "table" and #stats.month_reads > 0
    local show_genres = math.min(3, #genres)

    local user_h = Theme.s(86)
    local goal_h = Theme.s(146) + (has_rhythm and Theme.s(22) or 0)
    local metrics_h = has_secondary and Theme.s(132) or Theme.s(74)
    local genre_row_h = Theme.s(38)
    local genres_h = show_genres > 0 and (Theme.s(28) + m.gap_xs + show_genres * genre_row_h) or 0

    local total_h = m.gap_xs + user_h + m.gap_md + goal_h + m.gap_md + metrics_h + m.gap_lg
    if has_months then
        total_h = total_h + Theme.s(26) + m.gap_xs + m.chart_h + m.gap_lg
    end
    if show_genres > 0 then
        total_h = total_h + genres_h + m.gap_lg
    end
    total_h = total_h + Theme.s(18)

    local skey = hub:scrollKey()
    local info = Scroll.compute(total_h, h, Theme.s(64))
    local cur_scroll = Scroll.snap(hub:getScroll(skey), 1, info.max_scroll)
    hub.max_scroll = info.max_scroll
    hub.scroll_step = Theme.s(64)
    hub.scroll_page_step = math.max(Theme.s(160), h - Theme.s(80))
    hub:setScroll(skey, cur_scroll)
    Scroll.setBounds(hub, x, y, w, h, Theme.s(64))

    local cy = y + m.gap_xs - cur_scroll

    -- Editorial header without heavy outer box
    if cy + user_h > y and cy < y + h then
        local av_sz = Theme.s(68)
        local display_name = user.name or user.username or _("Connected")
        Canvas.avatar(bb, hub.avatar_path, display_name, px, cy + math.floor((user_h - Theme.s(8) - av_sz) / 2), av_sz, pal)
        local tx = px + av_sz + m.gap_md
        local tw = math.max(Theme.s(80), px + inner_w - tx)
        local ty = cy + Theme.s(8)
        Canvas.vcenterText(bb, display_name, tx, ty, tw, Theme.s(28), Theme.face("title"), pal.ink, { bold = true })
        ty = ty + Theme.s(28)
        if user.username and user.username ~= "" then
            Canvas.vcenterText(bb, "@" .. tostring(user.username), tx, ty, tw, Theme.s(21), Theme.face("small"), pal.ink)
            ty = ty + Theme.s(21)
        end
        if type(user.bio) == "string" and user.bio ~= "" then
            Canvas.vcenterText(bb, user.bio, tx, ty, tw, Theme.s(20), Theme.face("tiny"), pal.muted)
        end
        Canvas.divider(bb, px, cy + user_h - 1, inner_w, pal.soft, 1)
    end
    cy = cy + user_h + m.gap_md

    -- Annual Reading Goal card with strong visual hierarchy
    if cy + goal_h > y and cy < y + h then
        Canvas.box(bb, px, cy, inner_w, goal_h, { background = pal.bg, border_color = pal.border_strong, border_size = 2, radius = m.radius })
        local year = (stats and stats.year) or os.date("%Y")
        local g_pad = m.pad
        local g_inner = inner_w - g_pad * 2

        if stats and stats.goal_pct ~= nil then
            local pct_num = math.floor((tonumber(stats.goal_pct) or 0) + 0.5)
            local pct = math.max(0, math.min(1, (tonumber(stats.goal_pct) or 0) / 100))
            local pct_str = tostring(pct_num) .. "%"
            local pct_w = math.max(Theme.s(74), Canvas.textSize(pct_str, Theme.face("title"), Theme.s(120), true).w + Theme.s(6))
            Canvas.vcenterText(bb, _("Annual Reading Goal") .. " • " .. tostring(year), px + g_pad, cy + Theme.s(12), g_inner - pct_w, Theme.s(24), Theme.face("small"), pal.ink, { bold = true })
            Canvas.vcenterText(bb, pct_str, px + g_pad + g_inner - pct_w, cy + Theme.s(10), pct_w, Theme.s(30), Theme.face("title"), pal.ink, { bold = true })

            Canvas.vcenterText(bb, tostring(stats.goal_books or ""), px + g_pad, cy + Theme.s(42), g_inner, Theme.s(24), Theme.face("body"), pal.ink, { bold = true })
            local pages_line = (stats.goal_read_pages and stats.goal_total_pages)
                and (tostring(stats.goal_read_pages) .. " / " .. tostring(stats.goal_total_pages))
                or tostring(stats.goal_read_pages or "")
            if pages_line ~= "" then
                Canvas.vcenterText(bb, pages_line, px + g_pad, cy + Theme.s(66), g_inner, Theme.s(20), Theme.face("small"), pal.ink)
            end
            Canvas.progressBar(bb, px + g_pad, cy + Theme.s(92), g_inner, Theme.s(14), pct, pal.track, pal.fill)

            local pace = {}
            if stats.goal_current_pace then pace[#pace + 1] = tostring(stats.goal_current_pace) end
            if stats.goal_ideal_pace then pace[#pace + 1] = tostring(stats.goal_ideal_pace) end
            if #pace > 0 then
                Canvas.vcenterText(bb, table.concat(pace, "  •  "), px + g_pad, cy + Theme.s(114), g_inner, Theme.s(20), Theme.face("tiny"), pal.ink)
            end
            if has_rhythm then
                Canvas.vcenterText(bb, _("Reading rhythm") .. ": " .. tostring(stats.reading_rhythm), px + g_pad, cy + Theme.s(136), g_inner, Theme.s(20), Theme.face("tiny"), pal.ink)
            end
        else
            Canvas.vcenterText(bb, _("Annual Reading Goal") .. " • " .. tostring(year), px + g_pad, cy + Theme.s(12), g_inner, Theme.s(24), Theme.face("small"), pal.ink, { bold = true })
            local msg = hub.profile_offline and _("Offline. Connect to load reading stats.") or _("No goal data available yet.")
            Canvas.textBox(bb, msg, px + g_pad, cy + Theme.s(46), g_inner, 2, Theme.s(20), Theme.face("small"), pal.ink)
            if hub.profile_offline and hub.on_profile_refresh then
                local bw = Theme.s(140)
                Canvas.pill(bb, px + g_pad, cy + Theme.s(92), bw, Theme.s(36), _("Try again"), { active = true, pal = pal, face = Theme.face("tiny") })
                Canvas.hit(hub, px + g_pad, cy + Theme.s(92), bw, Theme.s(36), function()
                    hub.on_profile_refresh()
                end, "retry")
            end
        end
    end
    cy = cy + goal_h + m.gap_md

    -- Metrics strip (no heavy outer box; clean dividers)
    if cy + metrics_h > y and cy < y + h then
        Canvas.divider(bb, px, cy, inner_w, pal.soft, 1)
        local col_w = math.floor(inner_w / 3)
        local row1_h = Theme.s(74)
        local cols = {
            { lbl = _("Pagemeter"), val = (stats and stats.pages_read) or "—" },
            { lbl = _("Daily streak"), val = (stats and stats.streak) and T(_("%1 d"), tostring(stats.streak)) or "—" },
            { lbl = _("Avg. rating"), val = (stats and stats.average_rating) and (tostring(stats.average_rating) .. " ★") or "—" },
        }
        for i, col in ipairs(cols) do
            local cx = px + (i - 1) * col_w
            Canvas.centerText(bb, tostring(col.val), cx + 4, cy + Theme.s(12), col_w - 8, Theme.s(30), Theme.face("heading"), pal.ink, { bold = true })
            Canvas.centerText(bb, col.lbl, cx + 4, cy + Theme.s(44), col_w - 8, Theme.s(20), Theme.face("tiny"), pal.ink)
            if i < 3 then
                Canvas.rect(bb, cx + col_w, cy + Theme.s(16), 1, row1_h - Theme.s(30), pal.soft)
            end
        end
        if has_secondary then
            local ry2 = cy + row1_h
            Canvas.divider(bb, px, ry2, inner_w, pal.soft, 1)
            local col2_w = math.floor(inner_w / 2)
            local sec = {
                { lbl = _("Ratings"), val = stats.ratings_count ~= nil and tostring(stats.ratings_count) or "—" },
                { lbl = _("Reviews"), val = stats.reviews_count ~= nil and tostring(stats.reviews_count) or "—" },
            }
            for i, col in ipairs(sec) do
                local cx = px + (i - 1) * col2_w
                Canvas.centerText(bb, col.val, cx + 4, ry2 + Theme.s(8), col2_w - 8, Theme.s(26), Theme.face("heading"), pal.ink, { bold = true })
                Canvas.centerText(bb, col.lbl, cx + 4, ry2 + Theme.s(34), col2_w - 8, Theme.s(18), Theme.face("tiny"), pal.ink)
                if i == 1 then
                    Canvas.rect(bb, cx + col2_w, ry2 + Theme.s(12), 1, Theme.s(36), pal.soft)
                end
            end
        end
        Canvas.divider(bb, px, cy + metrics_h - 1, inner_w, pal.soft, 1)
    end
    cy = cy + metrics_h + m.gap_lg

    if has_months then
        if cy + Theme.s(26) > y and cy < y + h then
            Canvas.vcenterText(bb, _("Books read per month"), px, cy, inner_w, Theme.s(26), Theme.face("small"), pal.ink, { bold = true })
        end
        cy = cy + Theme.s(26) + m.gap_xs
        if cy + m.chart_h > y and cy < y + h then
            drawMonthlyChart(bb, stats.month_reads, px, cy, inner_w, m.chart_h, pal, m)
        end
        cy = cy + m.chart_h + m.gap_lg
    end

    if show_genres > 0 then
        if cy + Theme.s(28) > y and cy < y + h then
            Canvas.vcenterText(bb, _("Top genres"), px, cy, inner_w, Theme.s(28), Theme.face("small"), pal.ink, { bold = true })
        end
        cy = cy + Theme.s(28) + m.gap_xs
        local max_pct = 0
        for idx = 1, show_genres do
            local p = tonumber(genres[idx].percentage) or tonumber(genres[idx].count) or 0
            if p > max_pct then max_pct = p end
        end
        if max_pct <= 0 then max_pct = 1 end
        for idx = 1, show_genres do
            local g = genres[idx]
            if cy + genre_row_h > y and cy < y + h then
                local meta_parts = {}
                if g.count ~= nil and tonumber(g.count) then meta_parts[#meta_parts + 1] = tostring(math.floor(tonumber(g.count))) end
                if g.percentage ~= nil and tonumber(g.percentage) then meta_parts[#meta_parts + 1] = tostring(math.floor(tonumber(g.percentage) + 0.5)) .. "%" end
                local meta_txt = table.concat(meta_parts, " • ")
                local meta_w = meta_txt ~= "" and (Canvas.textSize(meta_txt, Theme.face("tiny"), Theme.s(120), false).w + Theme.s(8)) or 0
                Canvas.vcenterText(bb, tostring(g.title or ""), px, cy, math.max(Theme.s(80), inner_w - meta_w), Theme.s(22), Theme.face("small"), pal.ink, { bold = true })
                if meta_txt ~= "" then
                    Canvas.vcenterText(bb, meta_txt, px + inner_w - meta_w, cy, meta_w, Theme.s(22), Theme.face("tiny"), pal.ink)
                end
                local val = tonumber(g.percentage) or tonumber(g.count) or 0
                Canvas.progressBar(bb, px, cy + Theme.s(24), inner_w, Theme.s(6), math.max(0, math.min(1, val / max_pct)), pal.track, pal.fill)
            end
            cy = cy + genre_row_h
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
    local inner_w = w - pad * 2 - Theme.s(22)
    local skey = hub:scrollKey()
    local max_scroll, snapped_scroll = Scroll.list(hub, bb, outbox, x + pad, list_y, inner_w, list_h, hub:getScroll(skey), row_h, 0, function(entry, ry, _scrollable, idx, count)
        if type(entry) ~= "table" then return end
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
        elseif kind == "reading_dates" then
            sub = Stats.formatRange(entry.started_at, entry.finished_at) or _("Reading dates")
        elseif kind == "quote_create" then
            sub = _("Quote") .. (has_text and (" • " .. entry.text) or "")
        elseif kind == "quote_update" then
            sub = _("Edit quote") .. (has_text and (" • " .. entry.text) or "")
        elseif kind == "quote_delete" then
            sub = _("Delete quote") .. (has_text and (" • " .. entry.text) or "")
        else
            sub = tostring(entry.value or entry.progress or entry.status or entry.text or "")
        end
        local icon = (kind == "rating" and "star")
            or (kind == "status" and "status")
            or (kind == "reading_dates" and "clock")
            or ((kind == "comment" or kind == "quote_create" or kind == "quote_update" or kind == "quote_delete" or has_text) and "comment")
            or "sync"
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
    local inner_w = w - pad * 2 - Theme.s(22)
    local px = x + pad

    local title = details.title or book.title or book.book_title or _("Untitled")
    local subtitle = type(details.subtitle) == "string" and details.subtitle or ""
    local author = (type(details.author) == "string" and details.author ~= "" and details.author)
        or (type(details.authors) == "table" and type(details.authors.items) == "table" and type(details.authors.items[1]) == "table" and details.authors.items[1].name)
        or book.author
        or ""
    local publisher = details.publisher or options.publisher_name or options.publisher or book.publisher
    local pages = tonumber(details.pages or options.pages or book.pages)
    local year = details.year or options.year or book.year or extractAboutItem(details, "year")
    local isbn = details.isbn13 or details.isbn10
    local status = data.status or options.status or book.status
    local rating = tonumber(data.rating or options.rating or book.rating) or 0
    local community = extractCommunityRating(details)
    local reading_time = extractReadingTime(details, options, pages)
    local synopsis = extractSynopsis(details)
    local is_long = Canvas.utf8Len(synopsis) > SYNOPSIS_SHORT
    local shown_syn = (not data.expanded and is_long) and (Canvas.utf8Sub(synopsis, SYNOPSIS_SHORT) .. "…") or synopsis
    local syn_lines = synopsis ~= "" and Canvas.wrapLines(shown_syn, inner_w, Theme.face("small"), data.expanded and 30 or 6) or {}
    local syn_line_h = Theme.s(22)
    local history = type(data.history) == "table" and data.history or {}
    data.revealed_spoilers = data.revealed_spoilers or {}

    local act_row = {
        { id = "detail:status", label = _("Status"), icon = "status", cb = hub.on_detail_status },
        { id = "detail:rate", label = _("Rate"), icon = "star", cb = hub.on_detail_rate },
    }
    if data.is_linked then
        act_row[#act_row + 1] = { id = "detail:comment", label = _("Comment"), icon = "comment", cb = hub.on_detail_comment }
    end
    act_row[#act_row + 1] = {
        id = "detail:download",
        label = _("Download"),
        icon = "download",
        dimmed = not data.zlibrary_enabled,
        cb = hub.on_detail_download,
    }
    local two_rows = #act_row == 4 and inner_w < Theme.s(460)
    local act_row_h = two_rows and (Theme.s(42) * 2 + m.gap_sm) or Theme.s(42)

    local primary_exists = (data.is_linked and hub.on_detail_sync)
        or (data.can_open_book and hub.on_detail_open_book)
        or (data.can_link and hub.on_detail_link)
    local meta_row_exists = data.can_manage_metadata == true and (hub.on_detail_apply_metadata ~= nil or (data.metadata_applied and hub.on_detail_restore_metadata ~= nil))
    local dates_row_exists = hub.on_detail_dates ~= nil
    local quotes_row_exists = hub.on_detail_quotes ~= nil
    local dates_label = nil
    if dates_row_exists then
        local rdates = type(data.reading_dates) == "table" and data.reading_dates or {}
        local latest_d = rdates[#rdates]
        local range_txt = latest_d and Stats.formatRange(latest_d.started_at, latest_d.finished_at) or nil
        if range_txt then
            if #rdates > 1 then
                dates_label = T(_("%1 (%2 reads)"), range_txt, tostring(#rdates))
            else
                dates_label = range_txt
            end
        elseif type(options.latest_reading_date) == "string" and options.latest_reading_date ~= "" then
            local fallback_d = Stats.formatDisplay(options.latest_reading_date) or options.latest_reading_date
            dates_label = T(_("Reading dates: %1"), fallback_d)
        else
            dates_label = _("Reading dates: Not set")
        end
    end
    local rating_card_h = 0
    if community then
        local rows_h = math.min(5, #community.items) * Theme.s(18) + Theme.s(20)
        rating_card_h = math.max(Theme.s(98), rows_h)
    end

    local meta = {}
    if pages and pages > 0 then meta[#meta + 1] = T(_("%1 pages"), tostring(math.floor(pages))) end
    if year and tostring(year) ~= "" then meta[#meta + 1] = tostring(year) end
    local cw, ch = m.detail_cover_w, m.detail_cover_h
    local tx_hdr = px + cw + m.gap_md
    local tw_hdr = math.max(Theme.s(80), px + inner_w - tx_hdr)
    local title_lines = Canvas.wrapLines(title, tw_hdr, Theme.face("heading"), 3, true)
    local header_text_h = math.max(1, #title_lines) * Theme.s(25)
    if subtitle ~= "" and subtitle ~= title then header_text_h = header_text_h + Theme.s(19) end
    if author ~= "" then header_text_h = header_text_h + Theme.s(24) end
    if #meta > 0 then header_text_h = header_text_h + Theme.s(21) end
    if publisher and tostring(publisher) ~= "" then header_text_h = header_text_h + Theme.s(19) end
    if isbn and tostring(isbn) ~= "" then header_text_h = header_text_h + Theme.s(19) end
    if reading_time then header_text_h = header_text_h + Theme.s(19) end
    if status and status ~= "" and status ~= "none" then header_text_h = header_text_h + Theme.s(33) end
    if rating > 0 then header_text_h = header_text_h + Theme.s(22) end
    if data.progress_pct ~= nil then
        header_text_h = header_text_h + m.bar_h + Theme.s(6) + (data.progress_text and Theme.s(18) or 0)
    end
    local header_h = math.max(ch, header_text_h)

    local total_h = m.gap_sm + header_h + m.gap_md + act_row_h + m.gap_sm
    if primary_exists then total_h = total_h + Theme.s(46) + m.gap_md end
    if meta_row_exists then total_h = total_h + Theme.s(40) + m.gap_md end
    if dates_row_exists then total_h = total_h + Theme.s(40) + m.gap_md end
    if quotes_row_exists then total_h = total_h + Theme.s(40) + m.gap_md end
    if community then total_h = total_h + rating_card_h + m.gap_md end
    if #syn_lines > 0 then
        total_h = total_h + Theme.s(28) + (#syn_lines * syn_line_h) + (is_long and Theme.s(36) or 0) + m.gap_md
    end
    local hist_total_h = 0
    for _i, entry in ipairs(history) do
        if type(entry) == "table" then
            local has_body = type(entry.text) == "string" and entry.text ~= ""
            hist_total_h = hist_total_h + (has_body and Theme.s(68) or Theme.s(36)) + m.gap_sm
        end
    end
    if #history == 0 then hist_total_h = Theme.s(28) end
    total_h = total_h + Theme.s(28) + m.gap_xs + hist_total_h + m.gap_lg

    local skey = hub:scrollKey()
    local info = Scroll.compute(total_h, h, Theme.s(64))
    local cur_scroll = Scroll.snap(hub:getScroll(skey), 1, info.max_scroll)
    hub.max_scroll = info.max_scroll
    hub.scroll_step = Theme.s(64)
    hub.scroll_page_step = math.max(Theme.s(160), h - Theme.s(80))
    hub:setScroll(skey, cur_scroll)
    Scroll.setBounds(hub, x, y, w, h, Theme.s(64))

    local cy = y + m.gap_sm - cur_scroll

    if cy + header_h > y and cy < y + h then
        Canvas.cover(bb, data.cover_path, data.cover_image, title, px, cy, cw, ch, pal, { radius = Theme.s(6) })
        local tx = tx_hdr
        local tw = tw_hdr
        local ty = cy
        ty = ty + Canvas.textBox(bb, title, tx, ty, tw, 3, Theme.s(25), Theme.face("heading"), pal.ink, { bold = true })
        if subtitle ~= "" and subtitle ~= title then
            Canvas.vcenterText(bb, subtitle, tx, ty, tw, Theme.s(18), Theme.face("tiny"), pal.ink)
            ty = ty + Theme.s(19)
        end
        if author ~= "" then
            Canvas.vcenterText(bb, author, tx, ty + Theme.s(2), tw, Theme.s(21), Theme.face("small"), pal.ink)
            ty = ty + Theme.s(24)
        end
        if #meta > 0 then
            Canvas.vcenterText(bb, table.concat(meta, " • "), tx, ty, tw, Theme.s(20), Theme.face("small"), pal.ink)
            ty = ty + Theme.s(21)
        end
        if publisher and tostring(publisher) ~= "" then
            Canvas.vcenterText(bb, T(_("Publisher: %1"), tostring(publisher)), tx, ty, tw, Theme.s(19), Theme.face("tiny"), pal.ink)
            ty = ty + Theme.s(19)
        end
        if isbn and tostring(isbn) ~= "" then
            Canvas.vcenterText(bb, T(_("ISBN: %1"), tostring(isbn)), tx, ty, tw, Theme.s(19), Theme.face("tiny"), pal.ink)
            ty = ty + Theme.s(19)
        end
        if reading_time then
            Canvas.vcenterText(bb, T(_("Reading time: %1"), reading_time.value), tx, ty, tw, Theme.s(19), Theme.face("tiny"), pal.ink)
            ty = ty + Theme.s(19)
        end
        if status and status ~= "" and status ~= "none" then
            local lbl = hub.status_label_fn and hub.status_label_fn(status) or status
            local bw = math.min(tw, Canvas.pillWidth(lbl, { face = Theme.face("tiny"), bold = true }))
            local st = Theme.statusStyle(status, pal)
            Canvas.pill(bb, tx, ty + Theme.s(5), bw, Theme.s(24), lbl, {
                pal = pal,
                bg = st.bg,
                fg = st.fg,
                border = st.border,
                face = Theme.face("tiny"),
                radius = Theme.s(12),
            })
            ty = ty + Theme.s(33)
        end
        if rating > 0 then
            Canvas.vcenterText(bb, Canvas.starsText(rating), tx, ty, tw, Theme.s(20), Theme.face("small"), pal.star_text or pal.star)
            ty = ty + Theme.s(22)
        end
        if data.progress_pct ~= nil then
            Canvas.progressBar(bb, tx, ty + Theme.s(2), tw, m.bar_h, data.progress_pct, pal.track, pal.fill)
            if data.progress_text then
                Canvas.vcenterText(bb, data.progress_text, tx, ty + m.bar_h + Theme.s(4), tw, Theme.s(18), Theme.face("tiny"), pal.ink)
            end
        end
    end
    cy = cy + header_h + m.gap_md

    local ah = Theme.s(42)
    local gap = m.gap_sm
    local function drawActionPill(act, ax, ay, aw)
        local pill_opts = { active = false, pal = pal, icon = act.icon, face = Theme.face("small") }
        if act.dimmed then
            pill_opts.bg = pal.surface_alt
            pill_opts.fg = pal.muted
            pill_opts.border = pal.soft
            pill_opts.bold = false
        end
        Canvas.pill(bb, ax, ay, aw, ah, act.label, pill_opts)
        Canvas.hit(hub, ax, ay, aw, ah, function()
            if act.cb then act.cb(book) end
        end, act.id)
    end
    if two_rows then
        local aw = math.floor((inner_w - gap) / 2)
        for i, act in ipairs(act_row) do
            local row_idx = math.floor((i - 1) / 2)
            local col_idx = (i - 1) % 2
            local ax = px + col_idx * (aw + gap)
            local ay = cy + row_idx * (ah + gap)
            if ay + ah > y and ay < y + h then
                drawActionPill(act, ax, ay, aw)
            end
        end
        cy = cy + (ah * 2 + gap) + m.gap_sm
    else
        if cy + ah > y and cy < y + h then
            local aw = math.floor((inner_w - gap * (#act_row - 1)) / #act_row)
            for i, act in ipairs(act_row) do
                local ax = px + (i - 1) * (aw + gap)
                drawActionPill(act, ax, cy, aw)
            end
        end
        cy = cy + ah + m.gap_sm
    end

    if primary_exists then
        local ph = Theme.s(46)
        if cy + ph > y and cy < y + h then
            local ptxt, picon
            local pactive = true
            if data.is_linked and hub.on_detail_sync then
                ptxt = _("Sync now")
                picon = "sync"
            elseif data.can_open_book and hub.on_detail_open_book then
                ptxt = _("Read book")
                picon = "detail"
            elseif data.has_other_link then
                ptxt = _("Change linked edition")
                picon = "link"
                pactive = false
            else
                ptxt = _("Link this edition")
                picon = "link"
            end
            Canvas.pill(bb, px, cy, inner_w, ph, ptxt, { active = pactive, pal = pal, icon = picon, face = Theme.face("body") })
            Canvas.hit(hub, px, cy, inner_w, ph, function()
                if data.is_linked and hub.on_detail_sync then
                    hub.on_detail_sync(book)
                elseif data.can_open_book and hub.on_detail_open_book then
                    hub.on_detail_open_book(book)
                elseif data.can_link and hub.on_detail_link then
                    hub.on_detail_link(details.edition_id and details or book)
                end
            end, "detail:primary")
        end
        cy = cy + ph + m.gap_md
    else
        cy = cy + m.gap_xs
    end

    if meta_row_exists then
        local mh = Theme.s(40)
        local show_restore = data.metadata_applied and hub.on_detail_restore_metadata ~= nil
        if cy + mh > y and cy < y + h then
            if show_restore and hub.on_detail_apply_metadata ~= nil then
                local mw = math.floor((inner_w - gap) / 2)
                Canvas.pill(bb, px, cy, mw, mh, _("Update metadata"), {
                    active = false,
                    pal = pal,
                    face = Theme.face("tiny"),
                })
                Canvas.hit(hub, px, cy, mw, mh, function()
                    hub.on_detail_apply_metadata(details.edition_id and details or book)
                end, "detail:apply_metadata")
                Canvas.pill(bb, px + mw + gap, cy, inner_w - mw - gap, mh, _("Restore originals"), {
                    active = false,
                    pal = pal,
                    face = Theme.face("tiny"),
                })
                Canvas.hit(hub, px + mw + gap, cy, inner_w - mw - gap, mh, function()
                    hub.on_detail_restore_metadata(book)
                end, "detail:restore_metadata")
            elseif hub.on_detail_apply_metadata ~= nil then
                Canvas.pill(bb, px, cy, inner_w, mh, _("Update metadata"), {
                    active = false,
                    pal = pal,
                    face = Theme.face("small"),
                })
                Canvas.hit(hub, px, cy, inner_w, mh, function()
                    hub.on_detail_apply_metadata(details.edition_id and details or book)
                end, "detail:apply_metadata")
            else
                Canvas.pill(bb, px, cy, inner_w, mh, _("Restore originals"), {
                    active = false,
                    pal = pal,
                    face = Theme.face("small"),
                })
                Canvas.hit(hub, px, cy, inner_w, mh, function()
                    hub.on_detail_restore_metadata(book)
                end, "detail:restore_metadata")
            end
        end
        cy = cy + mh + m.gap_md
    end

    if dates_row_exists then
        local dh = Theme.s(40)
        if cy + dh > y and cy < y + h then
            Canvas.pill(bb, px, cy, inner_w, dh, dates_label or _("Reading dates"), {
                active = false,
                pal = pal,
                icon = "clock",
                face = Theme.face("small"),
            })
            Canvas.hit(hub, px, cy, inner_w, dh, function()
                hub.on_detail_dates(details.edition_id and details or book)
            end, "detail:dates")
        end
        cy = cy + dh + m.gap_md
    end

    if quotes_row_exists then
        local qh = Theme.s(40)
        if cy + qh > y and cy < y + h then
            local q_count = tonumber(data.local_highlights_count)
            local q_label = (q_count and q_count > 0)
                and T(_("Quotes (%1)"), tostring(q_count))
                or _("Quotes")
            Canvas.pill(bb, px, cy, inner_w, qh, q_label, {
                active = false,
                pal = pal,
                icon = "comment",
                face = Theme.face("small"),
            })
            Canvas.hit(hub, px, cy, inner_w, qh, function()
                hub.on_detail_quotes(details.edition_id and details or book)
            end, "detail:quotes")
        end
        cy = cy + qh + m.gap_md
    end

    if community then
        if cy + rating_card_h > y and cy < y + h then
            Canvas.box(bb, px, cy, inner_w, rating_card_h, {
                background = pal.bg,
                border_color = pal.border,
                border_size = 1,
                radius = m.radius,
            })
            local has_bars = #community.items > 0
            local left_w = has_bars and math.min(Theme.s(164), math.floor(inner_w * 0.36)) or (inner_w - m.pad * 2)
            local lx = px + m.gap_sm
            local avg_str = (community.average and community.average > 0) and string.format("%.1f", community.average) or "—"
            if has_bars then
                local content_top = cy + math.floor((rating_card_h - Theme.s(76)) / 2)
                Canvas.centerText(bb, avg_str, lx, content_top, left_w, Theme.s(36), Theme.face("title"), pal.ink, { bold = true })
                if community.average and community.average > 0 then
                    Canvas.centerText(bb, Canvas.starsText(community.average), lx, content_top + Theme.s(34), left_w, Theme.s(20), Theme.face("small"), pal.star_text or pal.star)
                end
                if community.total_label ~= "" then
                    Canvas.centerText(bb, community.total_label, lx, content_top + Theme.s(54), left_w, Theme.s(20), Theme.face("tiny"), pal.muted)
                end
                Canvas.rect(bb, px + left_w + m.gap_sm, cy + Theme.s(12), 1, rating_card_h - Theme.s(24), pal.soft)

                local bx = px + left_w + m.gap_sm + m.gap_md
                local bw_total = math.max(Theme.s(80), px + inner_w - bx - m.gap_md)
                local count_bars = math.min(5, #community.items)
                local label_w = Theme.s(46)
                for idx = 1, count_bars do
                    local lbl_txt = community.items[idx].label .. " ★"
                    local measured = Canvas.textSize(lbl_txt, Theme.face("tiny"), Theme.s(140), true).w + Theme.s(6)
                    if measured > label_w then label_w = measured end
                end
                label_w = math.min(math.floor(bw_total * 0.42), label_w)
                local pct_w = Theme.s(42)
                local bar_w = math.max(Theme.s(40), bw_total - label_w - pct_w - Theme.s(8))
                local bar_row_h = Theme.s(18)
                local by_start = cy + math.floor((rating_card_h - count_bars * bar_row_h) / 2)
                for idx = 1, count_bars do
                    local entry = community.items[idx]
                    local ry = by_start + (idx - 1) * bar_row_h
                    Canvas.vcenterText(bb, entry.label .. " ★", bx, ry, label_w, bar_row_h, Theme.face("tiny"), pal.ink, { bold = true })
                    Canvas.progressBar(bb, bx + label_w + Theme.s(2), ry + math.floor((bar_row_h - Theme.s(7)) / 2), bar_w, Theme.s(7), entry.percentage / 100, pal.track, pal.fill)
                    local ptxt = tostring(math.floor(entry.percentage + 0.5)) .. "%"
                    local pw = Canvas.textSize(ptxt, Theme.face("tiny"), pct_w, false).w
                    Canvas.vcenterText(bb, ptxt, bx + bw_total - pw, ry, pct_w, bar_row_h, Theme.face("tiny"), pal.muted)
                end
            else
                Canvas.vcenterText(bb, avg_str, lx + m.gap_xs, cy + Theme.s(10), Theme.s(64), Theme.s(38), Theme.face("title"), pal.ink, { bold = true })
                local rtx = lx + Theme.s(70)
                local rtw = math.max(Theme.s(80), inner_w - Theme.s(90))
                if community.average and community.average > 0 then
                    Canvas.vcenterText(bb, Canvas.starsText(community.average), rtx, cy + Theme.s(14), rtw, Theme.s(22), Theme.face("small"), pal.star_text or pal.star)
                end
                local sub = community.total_label ~= "" and community.total_label or _("Community rating")
                Canvas.vcenterText(bb, sub, rtx, cy + Theme.s(38), rtw, Theme.s(20), Theme.face("tiny"), pal.muted)
            end
        end
        cy = cy + rating_card_h + m.gap_md
    end

    if #syn_lines > 0 then
        if cy + Theme.s(28) > y and cy < y + h then
            Canvas.vcenterText(bb, _("Synopsis"), px, cy, inner_w, Theme.s(28), Theme.face("small"), pal.ink, { bold = true })
        end
        cy = cy + Theme.s(28)
        for _i, line in ipairs(syn_lines) do
            if cy + syn_line_h > y and cy < y + h then
                Canvas.vcenterText(bb, line, px, cy, inner_w, syn_line_h, Theme.face("small"), pal.ink)
            end
            cy = cy + syn_line_h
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

    if cy + Theme.s(28) > y and cy < y + h then
        Canvas.vcenterText(bb, _("Recent history"), px, cy, inner_w, Theme.s(28), Theme.face("small"), pal.ink, { bold = true })
    end
    cy = cy + Theme.s(28) + m.gap_xs

    if #history == 0 then
        if cy + Theme.s(28) > y and cy < y + h then
            Canvas.vcenterText(bb, _("No reading updates yet."), px, cy, inner_w, Theme.s(28), Theme.face("small"), pal.muted)
        end
    else
        for idx, entry in ipairs(history) do
            if type(entry) == "table" then
            local body = type(entry.text) == "string" and entry.text or ""
            local eh = body ~= "" and Theme.s(68) or Theme.s(36)
            if cy + eh > y and cy < y + h then
                Canvas.box(bb, px, cy, inner_w, eh, { background = pal.bg, border_color = pal.border, border_size = 1, radius = m.radius })
                local hinfo = type(entry.history) == "table" and entry.history or {}
                local parts = {}
                local entry_date = (entry.date and tostring(entry.date) ~= "" and tostring(entry.date))
                    or (entry.time_since_posted and tostring(entry.time_since_posted) ~= "" and tostring(entry.time_since_posted))
                    or nil
                if entry_date then parts[#parts + 1] = entry_date end
                if hinfo.pages_count and tostring(hinfo.pages_count) ~= "" then
                    parts[#parts + 1] = tostring(hinfo.pages_count)
                elseif hinfo.progress ~= nil then
                    parts[#parts + 1] = tostring(hinfo.progress) .. "%"
                end
                local hdr_y = body ~= "" and (cy + Theme.s(6)) or (cy + math.floor((eh - Theme.s(20)) / 2))
                Canvas.vcenterText(bb, table.concat(parts, " • "), px + m.gap_sm, hdr_y, inner_w - m.gap_sm * 2, Theme.s(20), Theme.face("tiny"), pal.ink, { bold = true })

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
    end

    Scroll.drawScrollbar(hub, bb, info.max_scroll, cur_scroll, pal)
end

function Pages.drawQuotes(hub, bb, data, x, y, w, h, pal, m)
    data = data or {}
    local pad = m.pad
    local inner_w = w - pad * 2 - Theme.s(22)
    local px = x + pad
    local local_items = type(data.local_items) == "table" and data.local_items or {}
    local remote_items = type(data.remote_items) == "table" and data.remote_items or {}
    local active_tab = data.tab or (#local_items > 0 and "local" or "remote")
    data.tab = active_tab

    local top_y = y + m.gap_sm
    local pill_h = Theme.s(38)
    local gap = m.gap_xs
    local tab_w = math.floor((inner_w - gap) / 2)

    local local_lbl = T(_("Highlights (%1)"), tostring(#local_items))
    local remote_lbl = T(_("Skoob (%1)"), tostring(#remote_items))
    Canvas.pill(bb, px, top_y, tab_w, pill_h, local_lbl, {
        active = active_tab == "local",
        pal = pal,
        face = Theme.face("small"),
    })
    Canvas.hit(hub, px, top_y, tab_w, pill_h, function()
        data.tab = "local"
        hub:setScroll(hub:scrollKey(), 0)
        hub:refresh()
    end, "quotes:tab_local")

    Canvas.pill(bb, px + tab_w + gap, top_y, inner_w - tab_w - gap, pill_h, remote_lbl, {
        active = active_tab == "remote",
        pal = pal,
        face = Theme.face("small"),
    })
    Canvas.hit(hub, px + tab_w + gap, top_y, inner_w - tab_w - gap, pill_h, function()
        data.tab = "remote"
        hub:setScroll(hub:scrollKey(), 0)
        hub:refresh()
    end, "quotes:tab_remote")

    top_y = top_y + pill_h + m.gap_sm

    local pending_count = 0
    for _i, item in ipairs(local_items) do
        if type(item) == "table" and not item.synced and not item.skipped and not item.pending_delete then
            pending_count = pending_count + 1
        end
    end

    local btn_h = Theme.s(40)
    if active_tab == "local" and pending_count > 0 and data.on_send_all then
        local bw = math.floor((inner_w - gap) / 2)
        Canvas.pill(bb, px, top_y, bw, btn_h, T(_("Send pending (%1)"), tostring(pending_count)), {
            active = true,
            pal = pal,
            icon = "sync",
            face = Theme.face("tiny"),
        })
        Canvas.hit(hub, px, top_y, bw, btn_h, function()
            data.on_send_all()
        end, "quotes:send_all")
        Canvas.pill(bb, px + bw + gap, top_y, inner_w - bw - gap, btn_h, _("+ New quote"), {
            active = false,
            pal = pal,
            face = Theme.face("tiny"),
        })
        Canvas.hit(hub, px + bw + gap, top_y, inner_w - bw - gap, btn_h, function()
            if data.on_new then data.on_new() end
        end, "quotes:new")
    else
        local bw = math.floor((inner_w - gap) / 2)
        Canvas.pill(bb, px, top_y, bw, btn_h, _("+ New quote"), {
            active = false,
            pal = pal,
            face = Theme.face("small"),
        })
        Canvas.hit(hub, px, top_y, bw, btn_h, function()
            if data.on_new then data.on_new() end
        end, "quotes:new")
        Canvas.pill(bb, px + bw + gap, top_y, inner_w - bw - gap, btn_h, _("Refresh"), {
            active = false,
            pal = pal,
            icon = "sync",
            face = Theme.face("small"),
        })
        Canvas.hit(hub, px + bw + gap, top_y, inner_w - bw - gap, btn_h, function()
            if data.on_refresh then data.on_refresh() end
        end, "quotes:refresh")
    end
    top_y = top_y + btn_h + m.gap_sm

    local items = active_tab == "local" and local_items or remote_items
    local list_h = math.max(Theme.s(80), y + h - top_y)
    local skey = hub:scrollKey()

    if #items == 0 then
        local empty_msg = active_tab == "local"
            and _("No local highlights found for this book.")
            or (data.offline
                and _("Offline. Connect to load your quotes from Skoob.")
                or _("You have not posted any quotes for this book yet."))
        Canvas.textBox(bb, empty_msg, px, top_y + Theme.s(28), inner_w, 3, Theme.s(22), Theme.face("small"), pal.muted, { align = "center" })
        hub.max_scroll = 0
        hub:setScroll(skey, 0)
        Scroll.drawScrollbar(hub, bb, 0, 0, pal)
        return
    end

    local card_h = Theme.s(122)
    local card_gap = m.gap_sm
    local max_scroll, snapped_scroll = Scroll.list(hub, bb, items, px, top_y, inner_w, list_h, hub:getScroll(skey), card_h, card_gap, function(entry, ry, _scrollable, idx, _count)
        Canvas.box(bb, px, ry, inner_w, card_h, {
            background = pal.bg,
            border_color = pal.border,
            border_size = 1,
            radius = m.radius,
        })
        local tx = px + m.gap_sm
        local tw = inner_w - m.gap_sm * 2
        if active_tab == "local" then
            local status_txt = entry.pending and _("Queued") or (entry.synced and _("Synced") or _("Send"))
            local st_w = Canvas.pillWidth(status_txt, { face = Theme.face("tiny"), bold = true })
            local quote_txt = "“" .. tostring(entry.text or "") .. "”"
            Canvas.textBox(bb, quote_txt, tx, ry + Theme.s(8), tw, 2, Theme.s(20), Theme.face("small"), pal.ink)

            local meta_parts = {}
            local loc = Quotes.formatLocation(entry)
            if loc then meta_parts[#meta_parts + 1] = loc end
            meta_parts[#meta_parts + 1] = Quotes.colorLabel(entry.color)
            local meta_str = table.concat(meta_parts, " • ")
            Canvas.vcenterText(bb, meta_str, tx, ry + Theme.s(54), math.max(Theme.s(60), tw - st_w - m.gap_xs), Theme.s(20), Theme.face("tiny"), pal.muted)

            if entry.note and entry.note ~= "" then
                Canvas.vcenterText(bb, entry.note, tx, ry + Theme.s(80), math.max(Theme.s(60), tw - st_w - m.gap_xs), Theme.s(22), Theme.face("tiny"), pal.ink)
            end

            Canvas.pill(bb, px + inner_w - m.gap_sm - st_w, ry + card_h - Theme.s(36), st_w, Theme.s(26), status_txt, {
                active = not entry.synced,
                pal = pal,
                face = Theme.face("tiny"),
                radius = Theme.s(13),
            })
            Canvas.hit(hub, px, ry, inner_w, card_h, function()
                if data.on_local_tap then data.on_local_tap(entry) end
            end, "quotes:local:" .. tostring(idx))
        else
            local quote_txt = "“" .. tostring(entry.title or "") .. "”"
            Canvas.textBox(bb, quote_txt, tx, ry + Theme.s(8), tw, 2, Theme.s(19), Theme.face("small"), pal.ink)

            local desc = type(entry.description) == "string" and entry.description or ""
            if desc ~= "" then
                Canvas.textBox(bb, desc, tx, ry + Theme.s(50), tw, 2, Theme.s(17), Theme.face("tiny"), pal.muted)
            end

            local meta_parts = { Quotes.colorLabel(entry.color) }
            if entry.time_since_posted and entry.time_since_posted ~= "" then
                meta_parts[#meta_parts + 1] = entry.time_since_posted
            end
            Canvas.vcenterText(bb, table.concat(meta_parts, " • "), tx, ry + card_h - Theme.s(26), tw, Theme.s(18), Theme.face("tiny"), pal.muted)

            Canvas.hit(hub, px, ry, inner_w, card_h, function()
                if data.on_remote_tap then data.on_remote_tap(entry) end
            end, "quotes:remote:" .. tostring(idx))
        end
    end)

    hub.max_scroll = max_scroll
    hub:setScroll(skey, snapped_scroll)
    Scroll.setBounds(hub, x, top_y, w, list_h, hub.scroll_step)
    Scroll.drawScrollbar(hub, bb, max_scroll, snapped_scroll, pal)
end

function Pages.drawSettings(hub, bb, data, x, y, w, h, pal, m)
    local rows = (data and data.rows) or hub.settings_rows or {}
    local pad = m.pad
    local inner_w = w - pad * 2 - Theme.s(22)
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
