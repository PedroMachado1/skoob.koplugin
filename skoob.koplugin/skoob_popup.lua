local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")

local Canvas = require("skoob_canvas")
local I18n = require("skoob_i18n")
local Theme = require("skoob_theme")

local _ = I18n._
local T = I18n.T

local SkoobPopup = InputContainer:extend({
    modal = true,
    covers_fullscreen = false,
})

local function formatSyncTime(ts)
    local num = tonumber(ts)
    if not num or num <= 0 then
        return _("Not synced yet")
    end
    local today = os.date("%Y-%m-%d")
    local d = os.date("%Y-%m-%d", num)
    if d == today then
        return T(_("Synced today at %1"), os.date("%H:%M", num))
    end
    return T(_("Synced on %1"), os.date("%d/%m %H:%M", num))
end

function SkoobPopup:init()
    self.hitboxes = {}
    self.card_rect = nil
    local sw, sh = Device.screen:getWidth(), Device.screen:getHeight()
    self.dimen = Geom:new({ x = 0, y = 0, w = sw, h = sh })
    self.ges_events = {
        TapPopup = {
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

function SkoobPopup:computeHeight(m)
    local header_h = Theme.s(56)
    if not self.connected then
        return header_h + 1 + m.pad + Theme.s(62) + m.gap_md + Theme.s(46) + m.gap_sm + Theme.s(44) + m.pad
    end
    local book_h = Theme.s(132)
    if self.link == nil then
        return header_h + 1 + m.pad + book_h + m.gap_md + Theme.s(46) + m.gap_sm + Theme.s(44) + m.pad
    end
    local circles_h = Theme.s(82)
    local buttons_h = Theme.s(44)
    local footer_h = Theme.s(26)
    return header_h + 1 + m.pad + book_h + m.gap_md + 1 + m.gap_md + circles_h + m.gap_md + buttons_h + m.gap_sm + footer_h + m.pad
end

function SkoobPopup:drawHeader(bb, x, y, w, pal, m)
    local header_h = Theme.s(56)
    local mark_sz = Theme.s(28)
    local mx = x + m.pad
    local my = y + math.floor((header_h - mark_sz) / 2)
    if not Canvas.icon(bb, "skoob_mark", mx, my, mark_sz, { pal = pal, invert = false }) then
        Canvas.box(bb, mx, my, mark_sz, mark_sz, { background = pal.button_bg, border = false, radius = Theme.s(6) })
        Canvas.centerText(bb, "S", mx, my, mark_sz, mark_sz, Theme.face("body"), pal.button_text, { bold = true })
    end

    local close_sz = Theme.s(38)
    local close_x = x + w - m.pad - close_sz
    local close_y = y + math.floor((header_h - close_sz) / 2)
    local icon_sz = Theme.s(18)
    if not Canvas.icon(bb, "close", close_x + math.floor((close_sz - icon_sz) / 2), close_y + math.floor((close_sz - icon_sz) / 2), icon_sz, { pal = pal }) then
        Canvas.centerText(bb, "×", close_x, close_y, close_sz, close_sz, Theme.face("heading"), pal.ink, { bold = true })
    end
    Canvas.hit(self, close_x, close_y, close_sz, close_sz, function()
        self:onClose()
    end, "close")

    local tx = mx + mark_sz + m.gap_sm
    local tw = math.max(Theme.s(80), close_x - tx - m.gap_sm)
    local pending = tonumber(self.pending_count) or 0
    local sub
    if not self.connected then
        sub = _("Not connected")
    elseif pending > 0 then
        sub = T(_("%1 update(s) queued offline"), tostring(pending))
    else
        sub = self.user_label or _("Connected")
    end
    Canvas.vcenterText(bb, "Skoob", tx, y + Theme.s(6), tw, Theme.s(26), Theme.face("heading"), pal.ink, { bold = true })
    Canvas.vcenterText(bb, sub, tx, y + Theme.s(30), tw, Theme.s(18), Theme.face("tiny"), pal.muted)

    Canvas.divider(bb, x + 2, y + header_h, w - 4, pal.soft, 1)
    return y + header_h + 1
end

function SkoobPopup:drawBookBlock(bb, x, y, w, pal, m)
    local cover_w = Theme.s(86)
    local cover_h = Theme.s(126)
    local title = (self.link and self.link.title) or self.doc_title or _("Open book")
    local author = (self.link and self.link.author) or self.doc_author or ""

    Canvas.cover(bb, self.cover_path, self.cover_image, title, x, y, cover_w, cover_h, pal, { radius = Theme.s(6) })
    if self.link ~= nil and self.on_details then
        Canvas.hit(self, x, y, cover_w, cover_h, function()
            UIManager:close(self)
            self.on_details()
        end, "cover")
    end

    local tx = x + cover_w + m.gap_md
    local tw = math.max(Theme.s(80), w - cover_w - m.gap_md)
    local cy = y
    cy = cy + Canvas.textBox(bb, title, tx, cy, tw, 2, Theme.s(23), Theme.face("heading"), pal.ink, { bold = true })
    if author ~= "" then
        Canvas.vcenterText(bb, author, tx, cy + Theme.s(2), tw, Theme.s(20), Theme.face("small"), pal.muted)
        cy = cy + Theme.s(22)
    end

    if self.link ~= nil then
        cy = cy + Theme.s(6)
        local badge_text = self.status_label or _("On bookshelf")
        local badge_w = math.min(tw, Canvas.pillWidth(badge_text, { face = Theme.face("tiny"), bold = true }))
        local st = Theme.statusStyle(self.link.status, pal)
        Canvas.pill(bb, tx, cy, badge_w, Theme.s(24), badge_text, {
            pal = pal,
            bg = st.bg,
            fg = st.fg,
            border = st.border,
            face = Theme.face("tiny"),
            bold = true,
            radius = Theme.s(12),
        })
        if (tonumber(self.link.rating) or 0) > 0 then
            local sx = tx + badge_w + m.gap_sm
            if sx + Theme.s(40) < tx + tw then
                Canvas.vcenterText(bb, Canvas.starsText(self.link.rating), sx, cy, tx + tw - sx, Theme.s(24), Theme.face("tiny"), pal.star_text or pal.star)
            end
        end
        cy = cy + Theme.s(30)

        local pct = math.max(0, math.min(1, tonumber(self.percent) or 0))
        Canvas.progressBar(bb, tx, cy, tw, m.bar_h, pct, pal.track, pal.fill)
        cy = cy + m.bar_h + Theme.s(4)
        local summary = self.progress_summary or T(_("%1% complete"), tostring(math.floor(pct * 100 + 0.5)))
        Canvas.vcenterText(bb, summary, tx, cy, tw, Theme.s(18), Theme.face("tiny"), pal.muted)
    else
        cy = cy + Theme.s(8)
        Canvas.textBox(bb, _("Link this book to a Skoob edition to sync your reading progress."), tx, cy, tw, 3, Theme.s(18), Theme.face("small"), pal.muted)
    end

    return y + Theme.s(134)
end

function SkoobPopup:paintTo(bb, _ox, _oy)
    Canvas.clearHits(self)
    local pal = Theme.palette()
    local m = Theme.metrics()
    local sw, sh = m.screen_w, m.screen_h
    local cw = math.min(m.card_w, sw - m.pad * 2)
    local ch = math.min(self:computeHeight(m), sh - m.pad * 2)
    local x = math.floor((sw - cw) / 2)
    local y = math.floor((sh - ch) / 2)
    self.card_rect = { x = x, y = y, w = cw, h = ch }

    Canvas.box(bb, x, y, cw, ch, {
        background = pal.bg,
        border_color = pal.border_strong,
        border_size = m.border_card,
        radius = m.radius_card,
    })

    local cy = self:drawHeader(bb, x, y, cw, pal, m)
    local ix = x + m.pad
    local iw = cw - m.pad * 2

    if not self.connected then
        cy = cy + m.pad
        Canvas.textBox(bb, _("Connect your Skoob account to sync reading progress, track your annual goal, browse your bookshelf, and rate books right from KOReader."), ix, cy, iw, 3, Theme.s(20), Theme.face("small"), pal.ink)
        cy = cy + Theme.s(62) + m.gap_md

        local btn_h = Theme.s(46)
        Canvas.pill(bb, ix, cy, iw, btn_h, _("Sign in to Skoob"), { active = true, pal = pal, face = Theme.face("body") })
        Canvas.hit(self, ix, cy, iw, btn_h, function()
            UIManager:close(self)
            if self.on_login then self.on_login() end
        end, "login")
        cy = cy + btn_h + m.gap_sm

        local sec_h = Theme.s(44)
        Canvas.pill(bb, ix, cy, iw, sec_h, _("Open Skoob Hub"), { active = false, pal = pal, face = Theme.face("body") })
        Canvas.hit(self, ix, cy, iw, sec_h, function()
            UIManager:close(self)
            if self.on_open_hub then self.on_open_hub() end
        end, "open_hub")
        return
    end

    cy = cy + m.pad
    cy = self:drawBookBlock(bb, ix, cy, iw, pal, m)

    if self.link == nil then
        cy = cy + m.gap_md
        local btn_h = Theme.s(46)
        Canvas.pill(bb, ix, cy, iw, btn_h, _("Link book to Skoob"), { active = true, pal = pal, icon = "link", face = Theme.face("body") })
        Canvas.hit(self, ix, cy, iw, btn_h, function()
            UIManager:close(self)
            if self.on_link then self.on_link() end
        end, "link")
        cy = cy + btn_h + m.gap_sm

        local sec_h = Theme.s(44)
        Canvas.pill(bb, ix, cy, iw, sec_h, _("Open Skoob Hub"), { active = false, pal = pal, icon = "shelf", face = Theme.face("body") })
        Canvas.hit(self, ix, cy, iw, sec_h, function()
            UIManager:close(self)
            if self.on_open_hub then self.on_open_hub() end
        end, "open_hub")
        return
    end

    cy = cy + m.gap_md
    Canvas.divider(bb, ix, cy, iw, pal.soft, 1)
    cy = cy + 1 + m.gap_md

    local r = Theme.s(26)
    local actions = {
        { id = "sync", label = _("Sync"), icon = "sync", active = self.syncing == true, cb = self.on_sync },
        { id = "comment", label = _("Comment"), icon = "comment", active = false, cb = self.on_comment },
        { id = "status", label = _("Status"), icon = "status", active = false, cb = self.on_status },
        { id = "rate", label = _("Rate"), icon = "star", active = false, cb = self.on_rate },
    }
    local col_w = math.floor(iw / #actions)
    local circle_y = cy + r + Theme.s(2)
    for i, act in ipairs(actions) do
        local cx = ix + math.floor((i - 0.5) * col_w)
        Canvas.circleButton(bb, cx, circle_y, r, {
            pal = pal,
            icon = act.icon,
            label = act.label,
            label_w = col_w - Theme.s(4),
            active = act.active,
        })
        Canvas.hit(self, cx - r - Theme.s(12), cy, (r + Theme.s(12)) * 2, Theme.s(82), function()
            if act.id == "sync" then
                self.syncing = true
                UIManager:setDirty(self, function()
                    local c = self.card_rect
                    return "ui", c and Geom:new(c) or self.dimen
                end)
                if type(UIManager.forceRePaint) == "function" then
                    pcall(function() UIManager:forceRePaint() end)
                end
            end
            UIManager:close(self)
            if act.cb then act.cb() end
        end, act.id)
    end
    cy = cy + Theme.s(82) + m.gap_md

    local btn_h = Theme.s(44)
    local half_w = math.floor((iw - m.gap_sm) / 2)
    Canvas.pill(bb, ix, cy, half_w, btn_h, _("Details & comments"), {
        active = false,
        pal = pal,
        face = Theme.face("small"),
    })
    Canvas.hit(self, ix, cy, half_w, btn_h, function()
        UIManager:close(self)
        if self.on_details then self.on_details() end
    end, "details")

    local rx = ix + half_w + m.gap_sm
    Canvas.pill(bb, rx, cy, iw - half_w - m.gap_sm, btn_h, _("Open Skoob Hub"), {
        active = true,
        pal = pal,
        face = Theme.face("small"),
    })
    Canvas.hit(self, rx, cy, iw - half_w - m.gap_sm, btn_h, function()
        UIManager:close(self)
        if self.on_open_hub then self.on_open_hub() end
    end, "open_hub")
    cy = cy + btn_h + m.gap_sm

    local pending = tonumber(self.pending_count) or 0
    local foot = pending > 0
        and T(_("%1 update(s) queued offline"), tostring(pending))
        or formatSyncTime(self.link and self.link.synced_at or nil)
    Canvas.centerText(bb, foot, ix, cy, iw, Theme.s(22), Theme.face("tiny"), pal.ink)
end

function SkoobPopup:onTapPopup(_arg, ges)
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

function SkoobPopup:onClose()
    UIManager:close(self)
    if self.on_close then
        self.on_close()
    end
    return true
end

function SkoobPopup:onShow()
    UIManager:setDirty(self, function()
        local c = self.card_rect
        return "ui", c and Geom:new(c) or self.dimen
    end)
    return true
end

function SkoobPopup:onCloseWidget()
    UIManager:setDirty(nil, function()
        local c = self.card_rect
        return "ui", c and Geom:new(c) or self.dimen
    end)
end

return SkoobPopup
