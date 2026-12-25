local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")

local Canvas = require("skoob_canvas")
local I18n = require("skoob_i18n")
local Pages = require("skoob_hub_pages")
local Scroll = require("skoob_scroll")
local Theme = require("skoob_theme")

local _ = I18n._
local T = I18n.T

local SkoobHub = InputContainer:extend({
    modal = false,
    covers_fullscreen = true,
})

SkoobHub.SHELF_LIMIT = 18

local TABS = {
    { id = "shelf", icon = "shelf", label_key = "Shelf" },
    { id = "search", icon = "search", label_key = "Search" },
    { id = "profile", icon = "profile", label_key = "Profile" },
    { id = "queue", icon = "queue", label_key = "Queue" },
}

local DETAIL_CALLBACK_KEYS = {
    "on_detail_status",
    "on_detail_rate",
    "on_detail_comment",
    "on_detail_dates",
    "on_detail_quotes",
    "on_detail_download",
    "on_detail_sync",
    "on_detail_open_book",
    "on_detail_link",
    "on_detail_apply_metadata",
    "on_detail_restore_metadata",
}

local FILTER_LABELS = {
    reading = "Reading",
    want_to_read = "Want to read",
    read = "Read (plural)",
    rereading = "Rereading",
    abandoned = "Abandoned",
    all = "All",
}

function SkoobHub:init()
    self.active_tab = self.active_tab or "shelf"
    self.page_stack = self.page_stack or {}
    self.scroll_state = self.scroll_state or {}
    self.shelf = self.shelf or { filter = "reading", sort = "default", view_mode = "grid", items = {}, page = 1, total_pages = 1 }
    self.search = self.search or { query = "", items = {}, can_link = false }
    self.outbox = self.outbox or {}
    self.hitboxes = {}
    self.max_scroll = 0
    self.scroll_step = Theme.s(64)
    self.scroll_page_step = Theme.s(300)
    self._cover_queue = {}
    self._cover_task = nil
    self._dragging_sb = false
    self._load_more_requested_page = nil

    local sw, sh = Device.screen:getWidth(), Device.screen:getHeight()
    self.dimen = Geom:new({ x = 0, y = 0, w = sw, h = sh })
    self.ges_events = {
        TapHub = { GestureRange:new({ ges = "tap", range = self.dimen }) },
        HoldHub = { GestureRange:new({ ges = "hold", range = self.dimen }) },
        SwipeHub = { GestureRange:new({ ges = "swipe", range = self.dimen }) },
        PanHub = { GestureRange:new({ ges = "pan", range = self.dimen }) },
        PanReleaseHub = { GestureRange:new({ ges = "pan_release", range = self.dimen }) },
    }
    if Device:hasKeys() then
        self.key_events = {
            Back = { { Device.input.group.Back } },
            PgFwd = { { Device.input.group.PgFwd } },
            PgBack = { { Device.input.group.PgBack } },
        }
    end
    self:applyTopPageCallbacks(true)
end

function SkoobHub:applyTopPageCallbacks(preserve_missing)
    local top = self:currentPage()
    local cbs = (top and top.name == "book_detail" and type(top.callbacks) == "table") and top.callbacks or nil
    for _i, key in ipairs(DETAIL_CALLBACK_KEYS) do
        if cbs ~= nil then
            self[key] = cbs[key]
        elseif not preserve_missing then
            self[key] = nil
        end
    end
end

function SkoobHub:switchTab(tab_id)
    self.page_stack = {}
    self.return_to_reader = false
    self.active_tab = tab_id
    self:applyTopPageCallbacks()
    self:cancelCoverQueue()
end

function SkoobHub:currentPage()
    if #self.page_stack > 0 then
        return self.page_stack[#self.page_stack]
    end
    return nil
end

function SkoobHub:scrollKey()
    local top = self:currentPage()
    if top then
        if top.name == "book_detail" then
            local id = (top.data and top.data.book and top.data.book.edition_id) or "0"
            return "detail:" .. tostring(id)
        end
        if top.name == "quotes" then
            local id = (top.data and top.data.edition_id) or "0"
            return "quotes:" .. tostring(id)
        end
        return "page:" .. tostring(top.name)
    end
    if self.active_tab == "shelf" then
        return "shelf:" .. tostring(self.shelf.filter or "reading") .. ":" .. tostring(self.shelf.view_mode or "grid")
    end
    return "tab:" .. tostring(self.active_tab)
end

function SkoobHub:getScroll(key)
    return self.scroll_state[key] or 0
end

function SkoobHub:setScroll(key, val)
    self.scroll_state[key] = math.max(0, math.floor(val or 0))
end

function SkoobHub:scrollToEnd()
    self:setScroll(self:scrollKey(), self.max_scroll or 0)
end

function SkoobHub:maybeLoadMore()
    if #self.page_stack > 0 or self.active_tab ~= "shelf" then
        return
    end
    local shelf = self.shelf or {}
    local cur_page = tonumber(shelf.page) or 1
    local total_pages = tonumber(shelf.total_pages) or 1
    if shelf.loading_more or shelf.offline or cur_page >= total_pages then
        return
    end
    local cur_scroll = self:getScroll(self:scrollKey())
    if (self.max_scroll or 0) > 0 and cur_scroll >= self.max_scroll and self._load_more_requested_page ~= cur_page then
        self._load_more_requested_page = cur_page
        if self.on_shelf_load_more then
            self.on_shelf_load_more()
        end
    end
end

function SkoobHub:scrollBy(delta)
    local key = self:scrollKey()
    local cur = self:getScroll(key)
    local next_val = math.max(0, math.min(self.max_scroll or 0, cur + delta))
    if next_val == cur then
        if delta > 0 then
            self:maybeLoadMore()
        end
        return false
    end
    self:setScroll(key, next_val)
    if delta > 0 then
        self:maybeLoadMore()
    end
    self:refresh()
    return true
end

function SkoobHub:update(patch)
    if type(patch) ~= "table" then
        return
    end
    for k, v in pairs(patch) do
        if k == "shelf" and type(v) == "table" then
            self.shelf = self.shelf or {}
            local old_page = self.shelf.page
            for sk, sv in pairs(v) do
                self.shelf[sk] = sv
            end
            if (v.page ~= nil and v.page ~= old_page)
                or v.loading_more == false
                or v.error ~= nil
                or v.offline == true then
                self._load_more_requested_page = nil
            end
            if v.items ~= nil and (v.page == nil or v.page == 1) and v.reset_scroll ~= false then
                local shelf_key = "shelf:" .. tostring(self.shelf.filter or "reading") .. ":" .. tostring(self.shelf.view_mode or "grid")
                self:setScroll(shelf_key, 0)
                self._load_more_requested_page = nil
            end
        elseif k == "search" and type(v) == "table" then
            self.search = self.search or {}
            for sk, sv in pairs(v) do
                self.search[sk] = sv
            end
        else
            self[k] = v
        end
    end
    self:refresh()
end

function SkoobHub:pushPage(name, data, callbacks)
    self.page_stack[#self.page_stack + 1] = { name = name, data = data or {}, callbacks = callbacks }
    self:applyTopPageCallbacks()
    self:refresh()
end

function SkoobHub:popPage()
    if #self.page_stack > 0 then
        table.remove(self.page_stack)
        if #self.page_stack == 0 and self.return_to_reader then
            self:onClose()
            return true
        end
        self:applyTopPageCallbacks()
        self:refresh()
        return true
    end
    return false
end

function SkoobHub:refresh()
    UIManager:setDirty(self, function()
        return "ui", self.dimen
    end)
end

function SkoobHub:cancelCoverQueue()
    if self._cover_task then
        UIManager:unschedule(self._cover_task)
        self._cover_task = nil
    end
    self._cover_queue = {}
end

function SkoobHub:enqueueMissingCovers(books)
    if type(books) ~= "table" or not self.download_cover_fn or not self.get_cover_fn then
        return
    end
    local seen = {}
    for _i, entry in ipairs(self._cover_queue) do
        seen[tostring(entry.edition_id)] = true
    end
    for _i, book in ipairs(books) do
        if type(book) == "table" then
            local eid = book.edition_id
            local url = book.cover_filename
            if eid and url and not seen[tostring(eid)] and self.get_cover_fn(book) == nil then
                seen[tostring(eid)] = true
                self._cover_queue[#self._cover_queue + 1] = { edition_id = eid, url = url }
            end
        end
    end
    if self._cover_task == nil and #self._cover_queue > 0 then
        local function step()
            self._cover_task = nil
            local next_item = table.remove(self._cover_queue, 1)
            if not next_item then
                return
            end
            local ok, downloaded, reason = pcall(self.download_cover_fn, next_item.edition_id, next_item.url)
            if ok and reason == "offline" then
                self._cover_queue = {}
                return
            end
            if ok and downloaded then
                self:refresh()
            end
            if #self._cover_queue > 0 then
                self._cover_task = step
                UIManager:scheduleIn(0.05, step)
            end
        end
        self._cover_task = step
        UIManager:scheduleIn(0.05, step)
    end
end

function SkoobHub:headerTitle()
    local top = self:currentPage()
    if top then
        if top.name == "book_detail" then return _("Book Details") end
        if top.name == "quotes" then return _("Quotes") end
        if top.name == "settings" then return _("Settings") end
        return tostring(top.name)
    end
    if not self.connected then
        return "Skoob"
    end
    if self.active_tab == "shelf" then
        local count = #(self.shelf and self.shelf.items or {})
        local base = (self.shelf and self.shelf.can_link) and _("Bookshelf • Link") or _("Bookshelf")
        return count > 0 and (base .. " (" .. tostring(count) .. ")") or base
    elseif self.active_tab == "search" then
        return _("Search")
    elseif self.active_tab == "profile" then
        return _("Profile & Goal")
    elseif self.active_tab == "queue" then
        local count = tonumber(self.pending_count) or #(self.outbox or {})
        return count > 0 and (_("Queue") .. " (" .. tostring(count) .. ")") or _("Queue")
    end
    return "Skoob"
end

function SkoobHub:drawHeader(bb, x, y, w, pal, m)
    local h = m.titlebar_h
    Canvas.rect(bb, x, y, w, h, pal.bg)

    local top = self:currentPage()
    local tx = x + m.pad
    local right_x = x + w - m.pad
    local icon_btn = Theme.s(42)

    local right_buttons_w = top and icon_btn or (icon_btn * 2)

    if top then
        local back_sz = Theme.s(22)
        if not Canvas.icon(bb, "back", tx + Theme.s(6), y + math.floor((h - back_sz) / 2), back_sz, { pal = pal }) then
            Canvas.centerText(bb, "‹", tx, y, Theme.s(30), h, Theme.face("title"), pal.ink, { bold = true })
        end
        tx = tx + Theme.s(36)
        local title_w = math.max(Theme.s(80), right_x - right_buttons_w - tx - m.gap_xs)
        Canvas.vcenterText(bb, self:headerTitle(), tx, y, title_w, h, Theme.face("heading"), pal.ink, { bold = true })
        Canvas.hit(self, x + m.pad, y, math.min(w - right_buttons_w - m.pad * 2, title_w + Theme.s(36)), h, function()
            if not self:popPage() then
                self:onClose()
            end
        end, "header:back")
    else
        local mark_sz = Theme.s(30)
        local my = y + math.floor((h - mark_sz) / 2)
        if not Canvas.icon(bb, "skoob_mark", tx, my, mark_sz, { pal = pal, invert = false }) then
            Canvas.box(bb, tx, my, mark_sz, mark_sz, { background = pal.button_bg, border = false, radius = Theme.s(6) })
            Canvas.centerText(bb, "S", tx, my, mark_sz, mark_sz, Theme.face("body"), pal.button_text, { bold = true })
        end
        tx = tx + mark_sz + m.gap_sm
        local title_w = math.max(Theme.s(80), right_x - right_buttons_w - tx - m.gap_xs)
        Canvas.vcenterText(bb, self:headerTitle(), tx, y, title_w, h, Theme.face("heading"), pal.ink, { bold = true })
    end

    local mx = right_x - icon_btn
    local my = y + math.floor((h - icon_btn) / 2)
    local isz = Theme.s(22)
    if not top then
        local cx = mx - icon_btn
        local csz = Theme.s(20)
        if not Canvas.icon(bb, "close", cx + math.floor((icon_btn - csz) / 2), my + math.floor((icon_btn - csz) / 2), csz, { pal = pal }) then
            Canvas.centerText(bb, "×", cx, my, icon_btn, icon_btn, Theme.face("heading"), pal.ink, { bold = true })
        end
        Canvas.hit(self, cx, my, icon_btn, icon_btn, function()
            self:onClose()
        end, "header:close")
    end
    if not Canvas.icon(bb, "more", mx + math.floor((icon_btn - isz) / 2), my + math.floor((icon_btn - isz) / 2), isz, { pal = pal }) then
        Canvas.centerText(bb, "⋮", mx, my, icon_btn, icon_btn, Theme.face("heading"), pal.ink, { bold = true })
    end
    Canvas.hit(self, mx, my, icon_btn, icon_btn, function()
        if self.on_header_menu then self.on_header_menu() end
    end, "header:more")

    if top then
        Canvas.divider(bb, x, y + h - 1, w, pal.soft, 1)
    end
    return y + h
end

function SkoobHub:drawShelfToolbar(bb, x, y, w, pal, m)
    local h = m.toolbar_h
    Canvas.rect(bb, x, y, w, h, pal.bg)

    local bh = Theme.s(38)
    local by = y + math.floor((h - bh) / 2)
    local gap = Theme.s(6)
    local lx = x + m.pad

    local shelf = self.shelf or {}
    local filter_key = FILTER_LABELS[shelf.filter or "reading"]
    local filter_lbl = (filter_key and _(filter_key)) or (self.status_label_fn and self.status_label_fn(shelf.filter)) or _("Reading")
    local filter_opts = {
        active = true,
        pal = pal,
        icon = "chevron_down",
        face = Theme.face("small"),
    }
    local sort_lbl = _("Sort")
    local sort_opts = {
        active = shelf.sort ~= nil and shelf.sort ~= "default",
        pal = pal,
        icon = "sort",
        face = Theme.face("small"),
    }
    local search_lbl = _("Search")
    local search_opts = {
        active = shelf.search_term ~= nil and shelf.search_term ~= "",
        pal = pal,
        icon = "search",
        face = Theme.face("small"),
    }

    local view_w = Theme.s(44)
    local filter_w = Canvas.pillWidth(filter_lbl, filter_opts)
    local sort_w = Canvas.pillWidth(sort_lbl, sort_opts)
    local search_w = Canvas.pillWidth(search_lbl, search_opts)
    local avail_row = math.max(Theme.s(120), w - m.pad * 2 - view_w - gap * 3)
    local min_pill_w = Theme.s(64)
    local total_pills = filter_w + sort_w + search_w
    if total_pills > avail_row then
        local excess = total_pills - avail_row
        local widths = { filter_w, sort_w, search_w }
        while excess > 0 do
            local best = 1
            for i = 2, 3 do
                if widths[i] > widths[best] then
                    best = i
                end
            end
            if widths[best] <= min_pill_w then
                break
            end
            local take = math.min(excess, widths[best] - min_pill_w)
            widths[best] = widths[best] - take
            excess = excess - take
        end
        filter_w, sort_w, search_w = widths[1], widths[2], widths[3]
    end

    Canvas.pill(bb, lx, by, filter_w, bh, filter_lbl, filter_opts)
    Canvas.hit(self, lx, by, filter_w, bh, function()
        if self.on_shelf_filter_prompt then self.on_shelf_filter_prompt() end
    end, "toolbar:filter")
    lx = lx + filter_w + gap

    Canvas.pill(bb, lx, by, sort_w, bh, sort_lbl, sort_opts)
    Canvas.hit(self, lx, by, sort_w, bh, function()
        if self.on_shelf_sort_prompt then self.on_shelf_sort_prompt() end
    end, "toolbar:sort")

    local rx = x + w - m.pad
    rx = rx - search_w
    Canvas.pill(bb, rx, by, search_w, bh, search_lbl, search_opts)
    Canvas.hit(self, rx, by, search_w, bh, function()
        if self.on_shelf_search then self.on_shelf_search() end
    end, "toolbar:search")

    rx = rx - gap - view_w
    local next_mode = (shelf.view_mode == "list") and "grid" or "list"
    Canvas.pill(bb, rx, by, view_w, bh, "", {
        active = false,
        pal = pal,
        icon = next_mode,
        icon_size = Theme.s(20),
    })
    Canvas.hit(self, rx, by, view_w, bh, function()
        if self.on_shelf_toggle_view then self.on_shelf_toggle_view(next_mode) end
    end, "toolbar:view")

    local out_y = y + h
    if shelf.search_term and shelf.search_term ~= "" then
        local ch = Theme.s(30)
        local chip_lbl = T(_("Filter: %1"), shelf.search_term) .. " ×"
        local chip_w = math.min(w - m.pad * 2, Canvas.pillWidth(chip_lbl, { face = Theme.face("tiny") }))
        Canvas.pill(bb, x + m.pad, out_y + Theme.s(2), chip_w, ch, chip_lbl, {
            active = false,
            pal = pal,
            face = Theme.face("tiny"),
        })
        Canvas.hit(self, x + m.pad, out_y + Theme.s(2), chip_w, ch, function()
            if self.on_shelf_clear_search then self.on_shelf_clear_search() end
        end, "toolbar:clear_search")
        out_y = out_y + ch + Theme.s(6)
    end
    return out_y
end

function SkoobHub:drawNavbar(bb, x, y, w, h, pal)
    Canvas.rect(bb, x, y, w, h, pal.bg)
    Canvas.divider(bb, x, y, w, pal.soft, 2)

    local tab_w = math.floor(w / #TABS)
    local icon_sz = Theme.s(28)
    local pending = tonumber(self.pending_count) or #(self.outbox or {})

    for i, tab in ipairs(TABS) do
        local tx = x + (i - 1) * tab_w
        local tw = (i == #TABS) and (w - (i - 1) * tab_w) or tab_w
        local active = (self.active_tab == tab.id) and (#self.page_stack == 0)
        local ix = tx + math.floor((tw - icon_sz) / 2)
        local iy = y + Theme.s(10)
        local tab_label = _(tab.label_key)
        if not Canvas.icon(bb, tab.icon, ix, iy, icon_sz, { pal = pal }) then
            Canvas.centerText(bb, Canvas.utf8First(tab_label, "•"), tx, iy, tw, icon_sz, Theme.face("heading"), pal.ink, { bold = true })
        end
        local lsz = Canvas.centerText(bb, tab_label, tx, y + Theme.s(40), tw, Theme.s(22), Theme.face("nav"), active and pal.ink or pal.muted, { bold = active })
        if active then
            local uw = math.max(Theme.s(28), lsz.w)
            local ux = tx + math.floor((tw - uw) / 2)
            Canvas.rect(bb, ux, y + h - Theme.s(5), uw, Theme.s(3), pal.button_bg)
        end
        if tab.id == "queue" and pending > 0 then
            local bsz = Theme.s(20)
            local bx = ix + icon_sz - Theme.s(4)
            local by = y + Theme.s(6)
            Canvas.box(bb, bx, by, bsz, bsz, { background = pal.button_bg, border = false, radius = math.floor(bsz / 2) })
            Canvas.centerText(bb, pending > 9 and "9+" or tostring(pending), bx, by, bsz, bsz, Theme.face("tiny"), pal.button_text, { bold = true })
        end

        Canvas.hit(self, tx, y, tw, h, function()
            self:switchTab(tab.id)
            if self.on_tab_change then
                self.on_tab_change(tab.id)
            end
            self:refresh()
        end, "tab:" .. tab.id, { kind = "tab" })
    end
end

function SkoobHub:paintTo(bb, _ox, _oy)
    Canvas.clearHits(self)
    local pal = Theme.palette()
    local m = Theme.metrics()
    local w, h = m.screen_w, m.screen_h
    Canvas.rect(bb, 0, 0, w, h, pal.bg)

    local top = self:currentPage()
    local header_h = m.titlebar_h

    if not self.connected and (not top or top.name ~= "settings") then
        Pages.drawDisconnected(self, bb, 0, header_h, w, h - header_h, pal, m)
        self:drawHeader(bb, 0, 0, w, pal, m)
        return
    end

    local body_bottom = h - m.nav_h
    local shelf = self.shelf or {}
    local show_shelf_toolbar = (top == nil and self.active_tab == "shelf")
    local toolbar_h = 0
    if show_shelf_toolbar then
        toolbar_h = m.toolbar_h
        if shelf.search_term and shelf.search_term ~= "" then
            toolbar_h = toolbar_h + Theme.s(30) + Theme.s(6)
        end
    end
    local body_y = header_h + toolbar_h
    local body_h = math.max(Theme.s(120), body_bottom - body_y)

    -- Paint scrollable body before chrome so partially scrolled items never bleed over header/toolbar/navbar.
    if top then
        if top.name == "book_detail" then
            Pages.drawBookDetail(self, bb, top.data, 0, body_y, w, body_h, pal, m)
        elseif top.name == "quotes" then
            Pages.drawQuotes(self, bb, top.data, 0, body_y, w, body_h, pal, m)
        elseif top.name == "settings" then
            Pages.drawSettings(self, bb, top.data, 0, body_y, w, body_h, pal, m)
        end
    else
        if self.active_tab == "shelf" then
            Pages.drawShelf(self, bb, 0, body_y, w, body_h, pal, m)
        elseif self.active_tab == "search" then
            Pages.drawSearch(self, bb, 0, body_y, w, body_h, pal, m)
        elseif self.active_tab == "profile" then
            Pages.drawProfile(self, bb, 0, body_y, w, body_h, pal, m)
        elseif self.active_tab == "queue" then
            Pages.drawQueue(self, bb, 0, body_y, w, body_h, pal, m)
        end
    end

    local hy = self:drawHeader(bb, 0, 0, w, pal, m)
    if show_shelf_toolbar then
        self:drawShelfToolbar(bb, 0, hy, w, pal, m)
    end
    self:drawNavbar(bb, 0, body_bottom, w, m.nav_h, pal)
end

function SkoobHub:onTapHub(_arg, ges)
    local pos = ges and ges.pos
    if not pos then return false end
    if Scroll.hitScrollbar(self, pos.x, pos.y) then
        local key = self:scrollKey()
        local changed, next_val = Scroll.applyY(self, pos.y, self:getScroll(key))
        if changed then
            self:setScroll(key, next_val)
            self:maybeLoadMore()
            self:refresh()
        end
        return true
    end
    local hit = Canvas.findHit(self, pos.x, pos.y, false)
    if hit and hit.callback then
        hit.callback()
        return true
    end
    return false
end

function SkoobHub:onHoldHub(_arg, ges)
    local pos = ges and ges.pos
    if not pos then return false end
    local hit = Canvas.findHit(self, pos.x, pos.y, true)
    if hit and hit.on_hold then
        hit.on_hold()
        return true
    end
    return false
end

function SkoobHub:onSwipeHub(_arg, ges)
    if not ges then return false end
    local dir = ges.direction
    local sw = Device.screen:getWidth()
    local top_zone = Theme.metrics().titlebar_h
    if dir == "east" and #self.page_stack > 0 and ges.pos and ges.pos.x < sw * 0.33 then
        self:popPage()
        return true
    end
    if dir == "south" and ges.pos and ges.pos.y <= top_zone then
        if self.on_top_swipe then
            return self.on_top_swipe(ges) == true
        end
        return false
    end
    if dir == "north" then
        return self:scrollBy(self.scroll_page_step or Theme.s(300))
    elseif dir == "south" then
        return self:scrollBy(-(self.scroll_page_step or Theme.s(300)))
    end
    return false
end

function SkoobHub:onPanHub(_arg, ges)
    local pos = ges and ges.pos
    if not pos then return false end
    if not self._pan_started then
        self._pan_started = true
        local origin = (ges and ges.start_pos) or pos
        if Scroll.hitScrollbar(self, origin.x, origin.y) then
            self._dragging_sb = true
        end
    end
    if self._dragging_sb then
        local rects = Scroll.paintDragThumb(self, Device.screen.bb, pos.y, Theme.palette())
        if rects then
            for _i, r in ipairs(rects) do
                UIManager:setDirty(nil, "fast", Geom:new(r))
            end
        end
        return true
    end
    return false
end

function SkoobHub:onPanReleaseHub(_arg, ges)
    self._pan_started = false
    if self._dragging_sb then
        self._dragging_sb = false
        local pos = ges and ges.pos
        if pos then
            local key = self:scrollKey()
            local changed, next_val = Scroll.applyY(self, pos.y, self:getScroll(key))
            if changed then
                self:setScroll(key, next_val)
                self:maybeLoadMore()
            end
        end
        self:refresh()
        return true
    end
    return false
end

function SkoobHub:onBack()
    if not self:popPage() then
        self:onClose()
    end
    return true
end

function SkoobHub:onPgFwd()
    return self:scrollBy(self.scroll_page_step or Theme.s(300))
end

function SkoobHub:onPgBack()
    return self:scrollBy(-(self.scroll_page_step or Theme.s(300)))
end

function SkoobHub:onClose()
    if self._closing then
        return true
    end
    self._closing = true
    self:cancelCoverQueue()
    UIManager:close(self)
    if self.on_close then
        self.on_close()
    end
    return true
end

function SkoobHub:onShow()
    self._closing = false
    UIManager:setDirty(self, function()
        return "ui", self.dimen
    end)
    return true
end

function SkoobHub:onCloseWidget()
    self._dragging_sb = false
    self._pan_started = false
    self:cancelCoverQueue()
    if self.on_widget_closed then
        self.on_widget_closed(self)
    end
    UIManager:setDirty(nil, function()
        return "ui", self.dimen
    end)
end

return SkoobHub
