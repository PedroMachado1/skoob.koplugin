local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")

local Canvas = require("skoob_canvas")
local I18n = require("skoob_i18n")
local Theme = require("skoob_theme")

local _ = I18n._
local T = I18n.T

local function withLoading(text, fn)
    local msg = InfoMessage:new({ text = text })
    UIManager:show(msg)
    if type(UIManager.forceRePaint) == "function" then
        pcall(function()
            UIManager:forceRePaint()
        end)
    end
    local function pack(...)
        return { n = select("#", ...), ... }
    end
    local res = pack(pcall(fn))
    UIManager:close(msg)
    if not res[1] then
        error(res[2], 0)
    end
    return unpack(res, 2, res.n)
end

local BaseSheet = InputContainer:extend({
    modal = true,
    covers_fullscreen = false,
})

function BaseSheet:init()
    self.hitboxes = {}
    self.card_rect = nil
    local sw, sh = Device.screen:getWidth(), Device.screen:getHeight()
    self.dimen = Geom:new({ x = 0, y = 0, w = sw, h = sh })
    self.ges_events = {
        TapSheet = {
            GestureRange:new({
                ges = "tap",
                range = self.dimen,
            }),
        },
    }
    if Device:hasKeys() then
        self.key_events = {
            Close = { { Device.input.group.Back } },
        }
    end
end

function BaseSheet:computeCard(card_h)
    local m = Theme.metrics()
    local sw, sh = m.screen_w, m.screen_h
    local cw = math.min(m.card_w, sw - m.pad * 2)
    local ch = math.min(card_h, sh - m.pad * 2)
    local cx = math.floor((sw - cw) / 2)
    local cy = math.floor((sh - ch) / 2)
    self.card_rect = { x = cx, y = cy, w = cw, h = ch }
    return cx, cy, cw, ch
end

function BaseSheet:drawShell(bb, x, y, w, h, title, subtitle, pal, m)
    Canvas.box(bb, x, y, w, h, {
        background = pal.bg,
        border_color = pal.border_strong,
        border_size = m.border_card,
        radius = m.radius_card,
    })

    local header_h = Theme.s(subtitle and subtitle ~= "" and 60 or 52)
    local close_sz = Theme.s(40)
    local close_x = x + w - m.pad - close_sz
    local close_y = y + math.floor((header_h - close_sz) / 2)
    local text_w = math.max(Theme.s(80), close_x - (x + m.pad) - m.gap_sm)

    if subtitle and subtitle ~= "" then
        Canvas.vcenterText(bb, title or "", x + m.pad, y + Theme.s(8), text_w, Theme.s(26), Theme.face("heading"), pal.ink, { bold = true })
        Canvas.vcenterText(bb, subtitle, x + m.pad, y + Theme.s(32), text_w, Theme.s(20), Theme.face("tiny"), pal.muted)
    else
        Canvas.vcenterText(bb, title or "", x + m.pad, y, text_w, header_h, Theme.face("heading"), pal.ink, { bold = true })
    end

    local icon_sz = Theme.s(20)
    if not Canvas.icon(bb, "close", close_x + math.floor((close_sz - icon_sz) / 2), close_y + math.floor((close_sz - icon_sz) / 2), icon_sz, { pal = pal }) then
        Canvas.centerText(bb, "×", close_x, close_y, close_sz, close_sz, Theme.face("title"), pal.ink, { bold = true })
    end
    Canvas.hit(self, close_x, close_y, close_sz, close_sz, function()
        self:onClose()
    end, "close")

    Canvas.divider(bb, x + 2, y + header_h, w - 4, pal.soft, 1)
    return y + header_h + 1
end

function BaseSheet:drawOptionRow(bb, x, y, w, h, label, opts, pal, m)
    opts = opts or {}
    local active = opts.active == true
    local icon_sz = Theme.s(22)
    local tx = x + m.pad
    if opts.icon then
        if Canvas.icon(bb, opts.icon, tx, y + math.floor((h - icon_sz) / 2), icon_sz, { pal = pal }) then
            tx = tx + icon_sz + m.gap_md
        end
    end
    local right_reserve = active and (icon_sz + m.gap_sm) or 0
    local tw = math.max(Theme.s(40), x + w - m.pad - tx - right_reserve)
    Canvas.vcenterText(bb, label, tx, y, tw, h, Theme.face("body"), pal.ink, { bold = active })
    if active then
        local cx = x + w - m.pad - icon_sz
        local cy = y + math.floor((h - icon_sz) / 2)
        if not Canvas.icon(bb, "check", cx, cy, icon_sz, { pal = pal }) then
            Canvas.centerText(bb, "✓", cx, y, icon_sz, h, Theme.face("body"), pal.ink, { bold = true })
        end
    end
    if opts.divider then
        Canvas.divider(bb, x + m.pad, y + h - 1, w - m.pad * 2, pal.soft, 1)
    end
end

function BaseSheet:paintTo(bb, _ox, _oy)
    Canvas.clearHits(self)
    self:draw(bb)
end

function BaseSheet:onTapSheet(_arg, ges)
    local pos = ges and ges.pos
    if not pos then
        return false
    end
    local hit = Canvas.findHit(self, pos.x, pos.y, false)
    if hit and hit.callback then
        hit.callback()
        return true
    end
    local c = self.card_rect
    if c and (pos.x < c.x or pos.x >= c.x + c.w or pos.y < c.y or pos.y >= c.y + c.h) then
        self:onClose()
        return true
    end
    return false
end

function BaseSheet:onClose()
    UIManager:close(self)
    if self.on_cancel then
        self.on_cancel()
    end
    return true
end

function BaseSheet:onShow()
    UIManager:setDirty(self, function()
        local c = self.card_rect
        return "ui", c and Geom:new(c) or self.dimen
    end)
    return true
end

function BaseSheet:onCloseWidget()
    UIManager:setDirty(nil, function()
        local c = self.card_rect
        return "ui", c and Geom:new(c) or self.dimen
    end)
end

local StatusPicker = BaseSheet:extend({})

function StatusPicker:draw(bb)
    local pal = Theme.palette()
    local m = Theme.metrics()
    local statuses = self.statuses or {}
    local row_h = Theme.s(54)
    local header_h = Theme.s(self.book_title and self.book_title ~= "" and 60 or 52)
    local card_h = header_h + 1 + (#statuses * row_h) + m.gap_xs
    local x, y, w, h = self:computeCard(card_h)
    local cy = self:drawShell(bb, x, y, w, h, _("Select reading status"), self.book_title, pal, m)

    for idx, item in ipairs(statuses) do
        if cy + row_h > y + h then
            break
        end
        local is_active = item.key == self.current_status
        self:drawOptionRow(bb, x, cy, w, row_h, item.label, {
            icon = "status",
            active = is_active,
            divider = idx < #statuses,
        }, pal, m)
        Canvas.hit(self, x, cy, w, row_h, function()
            UIManager:close(self)
            if self.on_select then
                self.on_select(item)
            end
        end, "status:" .. tostring(item.key))
        cy = cy + row_h
    end
end

local RatingPicker = BaseSheet:extend({})

function RatingPicker:draw(bb)
    local pal = Theme.palette()
    local m = Theme.metrics()
    local header_h = Theme.s(self.book_title and self.book_title ~= "" and 60 or 52)
    local card_h = header_h + 1 + m.pad + Theme.s(26) + m.gap_sm + Theme.s(52) + m.gap_md + Theme.s(44) + m.pad
    local x, y, w, h = self:computeCard(card_h)
    local cy = self:drawShell(bb, x, y, w, h, self.custom_title or _("Rate this book"), self.book_title, pal, m)

    local current = math.floor((tonumber(self.current_rating) or 0) + 0.5)
    local inner_w = w - m.pad * 2
    local info = current > 0 and T(_("%1 / 5 stars"), tostring(current)) or _("Tap a star to rate")
    Canvas.centerText(bb, info, x + m.pad, cy + m.pad, inner_w, Theme.s(26), Theme.face("small"), pal.muted)
    cy = cy + m.pad + Theme.s(26) + m.gap_sm

    local gap = m.gap_xs
    local btn_w = math.floor((inner_w - gap * 4) / 5)
    local btn_h = Theme.s(52)
    for stars = 1, 5 do
        local bx = x + m.pad + (stars - 1) * (btn_w + gap)
        local filled = stars <= current
        Canvas.pill(bb, bx, cy, btn_w, btn_h, tostring(stars) .. " ★", {
            active = filled,
            pal = pal,
            bg = filled and (pal.is_color and pal.star or pal.button_bg) or pal.bg,
            fg = filled and (pal.star_fg or pal.button_text) or pal.ink,
            border = filled and (pal.is_color and pal.star or pal.button_bg) or pal.border,
            face = Theme.face("small"),
            bold = true,
            radius = m.radius,
        })
        Canvas.hit(self, bx, cy, btn_w, btn_h, function()
            UIManager:close(self)
            if self.on_select then
                self.on_select(stars)
            end
        end, "rate:" .. tostring(stars))
    end
    cy = cy + btn_h + m.gap_md

    local later_h = Theme.s(44)
    Canvas.pill(bb, x + m.pad, cy, inner_w, later_h, _("Not now"), {
        active = false,
        pal = pal,
        face = Theme.face("body"),
    })
    Canvas.hit(self, x + m.pad, cy, inner_w, later_h, function()
        self:onClose()
    end, "later")
end

local BookContextSheet = BaseSheet:extend({})

function BookContextSheet:draw(bb)
    local pal = Theme.palette()
    local m = Theme.metrics()
    local book = self.book or {}
    local actions = self.actions or {}
    local row_h = Theme.s(50)
    local top_h = Theme.s(112)
    local card_h = top_h + 1 + (#actions * row_h) + m.gap_xs
    local x, y, w, h = self:computeCard(card_h)

    Canvas.box(bb, x, y, w, h, {
        background = pal.bg,
        border_color = pal.border_strong,
        border_size = m.border_card,
        radius = m.radius_card,
    })

    local cover_w = Theme.s(58)
    local cover_h = Theme.s(84)
    local cx = x + m.pad
    local cy = y + math.floor((top_h - cover_h) / 2)
    local title = book.title or book.book_title or _("Untitled")
    Canvas.cover(bb, self.cover_path, nil, title, cx, cy, cover_w, cover_h, pal, { radius = Theme.s(4) })

    local close_sz = Theme.s(36)
    local close_x = x + w - m.pad - close_sz
    local close_y = y + Theme.s(10)
    local icon_sz = Theme.s(18)
    if not Canvas.icon(bb, "close", close_x + math.floor((close_sz - icon_sz) / 2), close_y + math.floor((close_sz - icon_sz) / 2), icon_sz, { pal = pal }) then
        Canvas.centerText(bb, "×", close_x, close_y, close_sz, close_sz, Theme.face("heading"), pal.ink, { bold = true })
    end
    Canvas.hit(self, close_x, close_y, close_sz, close_sz, function()
        self:onClose()
    end, "close")

    local tx = cx + cover_w + m.gap_md
    local tw = math.max(Theme.s(80), close_x - tx - m.gap_xs)
    local ty = y + Theme.s(14)
    ty = ty + Canvas.textBox(bb, title, tx, ty, tw, 2, Theme.s(22), Theme.face("heading"), pal.ink, { bold = true })
    if book.author and book.author ~= "" then
        Canvas.vcenterText(bb, book.author, tx, ty + Theme.s(2), tw, Theme.s(20), Theme.face("small"), pal.muted)
        ty = ty + Theme.s(22)
    end
    local meta = {}
    if self.status_label and self.status_label ~= "" then
        meta[#meta + 1] = self.status_label
    end
    local pages = tonumber(book.pages)
    if pages and pages > 0 then
        meta[#meta + 1] = T(_("%1 pages"), tostring(math.floor(pages)))
    end
    if #meta > 0 then
        Canvas.vcenterText(bb, table.concat(meta, " • "), tx, ty + Theme.s(2), tw, Theme.s(18), Theme.face("tiny"), pal.muted)
    end

    local ry = y + top_h
    Canvas.divider(bb, x + 2, ry, w - 4, pal.soft, 1)
    ry = ry + 1

    for idx, act in ipairs(actions) do
        self:drawOptionRow(bb, x, ry, w, row_h, act.label, {
            icon = act.icon,
            active = false,
            divider = idx < #actions,
        }, pal, m)
        Canvas.hit(self, x, ry, w, row_h, function()
            UIManager:close(self)
            if act.callback then
                act.callback()
            end
        end, "act:" .. tostring(act.id or idx))
        ry = ry + row_h
    end
end

local ListChoiceSheet = BaseSheet:extend({})

function ListChoiceSheet:drawList(bb, title, items, active_key, key_field, icon_name)
    local pal = Theme.palette()
    local m = Theme.metrics()
    local list = items or {}
    local row_h = Theme.s(52)
    local header_h = Theme.s(52)
    local card_h = header_h + 1 + (#list * row_h) + m.gap_xs
    local x, y, w, h = self:computeCard(card_h)
    local cy = self:drawShell(bb, x, y, w, h, title, nil, pal, m)

    for idx, item in ipairs(list) do
        if cy + row_h > y + h then
            break
        end
        local key = item[key_field or "key"]
        local is_active = key == active_key
        self:drawOptionRow(bb, x, cy, w, row_h, item.label, {
            icon = item.icon or icon_name,
            active = is_active,
            divider = idx < #list,
        }, pal, m)
        Canvas.hit(self, x, cy, w, row_h, function()
            UIManager:close(self)
            if self.on_select then
                self.on_select(key, item)
            end
        end, "choice:" .. tostring(key or idx))
        cy = cy + row_h
    end
end

local ShelfFilterSheet = ListChoiceSheet:extend({})

function ShelfFilterSheet:draw(bb)
    self:drawList(bb, _("Filter bookshelf"), self.filters, self.active_filter, "key", "status")
end

local SortSheet = ListChoiceSheet:extend({})

function SortSheet:draw(bb)
    self:drawList(bb, _("Sort books"), self.options, self.active_sort, "key", "sort")
end

local ActionsSheet = BaseSheet:extend({})

function ActionsSheet:draw(bb)
    local pal = Theme.palette()
    local m = Theme.metrics()
    local actions = self.actions or {}
    local row_h = Theme.s(52)
    local header_h = Theme.s(52)
    local card_h = header_h + 1 + (#actions * row_h) + m.gap_xs
    local x, y, w, h = self:computeCard(card_h)
    local cy = self:drawShell(bb, x, y, w, h, self.title or "Skoob", nil, pal, m)

    for idx, act in ipairs(actions) do
        if cy + row_h > y + h then
            break
        end
        self:drawOptionRow(bb, x, cy, w, row_h, act.label, {
            icon = act.icon,
            active = false,
            divider = idx < #actions,
        }, pal, m)
        Canvas.hit(self, x, cy, w, row_h, function()
            UIManager:close(self)
            if act.callback then
                act.callback()
            end
        end, "menu:" .. tostring(act.id or idx))
        cy = cy + row_h
    end
end

return {
    withLoading = withLoading,
    StatusPicker = StatusPicker,
    RatingPicker = RatingPicker,
    BookContextSheet = BookContextSheet,
    ShelfFilterSheet = ShelfFilterSheet,
    SortSheet = SortSheet,
    ActionsSheet = ActionsSheet,
}
