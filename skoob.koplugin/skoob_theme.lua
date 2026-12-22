local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local Screen = require("device").screen
local Size = require("ui/size")

local Theme = {}

local function isColor()
    if Screen == nil or type(Screen.isColorScreen) ~= "function" then
        return false
    end
    local ok, result = pcall(function()
        return Screen:isColorScreen()
    end)
    return ok and result == true
end

local function isNight()
    if G_reader_settings == nil or type(G_reader_settings.isTrue) ~= "function" then
        return false
    end
    local ok, result = pcall(function()
        return G_reader_settings:isTrue("night_mode")
    end)
    return ok and result == true
end

local function readZenAccent()
    local accent_mod = package.loaded["common/ui/accent"]
    if type(accent_mod) ~= "table" then
        return nil, nil
    end
    local ok, enabled = pcall(function()
        return accent_mod.isEnabled and accent_mod.isEnabled() == true
    end)
    if not ok or not enabled then
        return nil, nil
    end
    local ok_bg, bg = pcall(function()
        return accent_mod.color and accent_mod.color()
    end)
    local ok_fg, fg = pcall(function()
        return accent_mod.foreground and accent_mod.foreground()
    end)
    if ok_bg and bg and ok_fg and fg then
        return bg, fg
    end
    return nil, nil
end

function Theme.isColor()
    return isColor()
end

function Theme.isNight()
    return isNight()
end

function Theme.s(value)
    return math.floor(Screen:scaleBySize(value) + 0.5)
end

local function canHWInvert()
    if Screen == nil or type(Screen.canHWInvert) ~= "function" then
        return false
    end
    local ok, res = pcall(function()
        return Screen:canHWInvert()
    end)
    return ok and res == true
end

function Theme.palette()
    local color = isColor()
    local night = isNight()
    local e_ink_sw_night = (not color) and night and (not canHWInvert())
    local zen_bg, zen_fg = readZenAccent()

    local pal
    if color and night then
        pal = {
            accent = Blitbuffer.colorFromString("#1D9BF0"),
            accent_soft = Blitbuffer.colorFromString("#1C3448"),
            accent_text = Blitbuffer.colorFromString("#FFFFFF"),
            bg = Blitbuffer.colorFromString("#15202B"),
            surface = Blitbuffer.colorFromString("#15202B"),
            surface_alt = Blitbuffer.colorFromString("#1E2C3A"),
            ink = Blitbuffer.colorFromString("#F7F9F9"),
            text = Blitbuffer.colorFromString("#F7F9F9"),
            muted = Blitbuffer.colorFromString("#8B98A5"),
            text_muted = Blitbuffer.colorFromString("#8B98A5"),
            soft = Blitbuffer.colorFromString("#2C3B47"),
            track = Blitbuffer.colorFromString("#2C3B47"),
            border = Blitbuffer.colorFromString("#38444D"),
            border_strong = Blitbuffer.colorFromString("#1D9BF0"),
            button_bg = Blitbuffer.colorFromString("#1D9BF0"),
            button_text = Blitbuffer.colorFromString("#FFFFFF"),
            fill = Blitbuffer.colorFromString("#1D9BF0"),
            badge_bg = Blitbuffer.colorFromString("#1C3448"),
            badge_fg = Blitbuffer.colorFromString("#7AC8FF"),
            badge_border = Blitbuffer.colorFromString("#1D9BF0"),
            star = Blitbuffer.colorFromString("#F5B301"),
            chart_bar = Blitbuffer.colorFromString("#1D9BF0"),
            chart_empty = Blitbuffer.colorFromString("#2C3B47"),
            is_color = true,
            is_night = true,
        }
    elseif color then
        pal = {
            accent = Blitbuffer.colorFromString("#1D9BF0"),
            accent_soft = Blitbuffer.colorFromString("#E8F5FD"),
            accent_text = Blitbuffer.colorFromString("#FFFFFF"),
            bg = Blitbuffer.colorFromString("#FFFFFF"),
            surface = Blitbuffer.colorFromString("#FFFFFF"),
            surface_alt = Blitbuffer.colorFromString("#F7F9FA"),
            ink = Blitbuffer.colorFromString("#0F1419"),
            text = Blitbuffer.colorFromString("#0F1419"),
            muted = Blitbuffer.colorFromString("#536471"),
            text_muted = Blitbuffer.colorFromString("#536471"),
            soft = Blitbuffer.colorFromString("#E1E8ED"),
            track = Blitbuffer.colorFromString("#E1E8ED"),
            border = Blitbuffer.colorFromString("#CFD9DE"),
            border_strong = Blitbuffer.colorFromString("#0F1419"),
            button_bg = Blitbuffer.colorFromString("#1D9BF0"),
            button_text = Blitbuffer.colorFromString("#FFFFFF"),
            fill = Blitbuffer.colorFromString("#1D9BF0"),
            badge_bg = Blitbuffer.colorFromString("#E8F5FD"),
            badge_fg = Blitbuffer.colorFromString("#0B6FB8"),
            badge_border = Blitbuffer.colorFromString("#1D9BF0"),
            star = Blitbuffer.colorFromString("#F5A623"),
            chart_bar = Blitbuffer.colorFromString("#1D9BF0"),
            chart_empty = Blitbuffer.colorFromString("#DDE5EA"),
            is_color = true,
            is_night = false,
        }
    elseif e_ink_sw_night then
        local dark_gray = Blitbuffer.COLOR_DARK_GRAY or Blitbuffer.COLOR_GRAY_4
        local light_gray = Blitbuffer.COLOR_LIGHT_GRAY or Blitbuffer.COLOR_GRAY_E
        pal = {
            accent = Blitbuffer.COLOR_WHITE,
            accent_soft = Blitbuffer.COLOR_BLACK,
            accent_text = Blitbuffer.COLOR_BLACK,
            bg = Blitbuffer.COLOR_BLACK,
            surface = Blitbuffer.COLOR_BLACK,
            surface_alt = Blitbuffer.COLOR_BLACK,
            ink = Blitbuffer.COLOR_WHITE,
            text = Blitbuffer.COLOR_WHITE,
            muted = light_gray,
            text_muted = light_gray,
            soft = dark_gray,
            track = dark_gray,
            border = Blitbuffer.COLOR_WHITE,
            border_strong = Blitbuffer.COLOR_WHITE,
            button_bg = Blitbuffer.COLOR_WHITE,
            button_text = Blitbuffer.COLOR_BLACK,
            fill = Blitbuffer.COLOR_WHITE,
            badge_bg = Blitbuffer.COLOR_BLACK,
            badge_fg = Blitbuffer.COLOR_WHITE,
            badge_border = Blitbuffer.COLOR_WHITE,
            star = Blitbuffer.COLOR_WHITE,
            chart_bar = Blitbuffer.COLOR_WHITE,
            chart_empty = dark_gray,
            is_color = false,
            is_night = true,
        }
    else
        local dark_gray = Blitbuffer.COLOR_DARK_GRAY or Blitbuffer.COLOR_GRAY_4
        local light_gray = Blitbuffer.COLOR_LIGHT_GRAY or Blitbuffer.COLOR_GRAY_E
        pal = {
            accent = Blitbuffer.COLOR_BLACK,
            accent_soft = Blitbuffer.COLOR_WHITE,
            accent_text = Blitbuffer.COLOR_WHITE,
            bg = Blitbuffer.COLOR_WHITE,
            surface = Blitbuffer.COLOR_WHITE,
            surface_alt = Blitbuffer.COLOR_WHITE,
            ink = Blitbuffer.COLOR_BLACK,
            text = Blitbuffer.COLOR_BLACK,
            muted = dark_gray,
            text_muted = dark_gray,
            soft = light_gray,
            track = light_gray,
            border = Blitbuffer.COLOR_BLACK,
            border_strong = Blitbuffer.COLOR_BLACK,
            button_bg = Blitbuffer.COLOR_BLACK,
            button_text = Blitbuffer.COLOR_WHITE,
            fill = Blitbuffer.COLOR_BLACK,
            badge_bg = Blitbuffer.COLOR_WHITE,
            badge_fg = Blitbuffer.COLOR_BLACK,
            badge_border = Blitbuffer.COLOR_BLACK,
            star = Blitbuffer.COLOR_BLACK,
            chart_bar = Blitbuffer.COLOR_BLACK,
            chart_empty = light_gray,
            is_color = false,
            is_night = false,
        }
    end

    if zen_bg and zen_fg then
        pal.button_bg = zen_bg
        pal.button_text = zen_fg
        if color then
            pal.accent = zen_bg
            pal.accent_text = zen_fg
            pal.fill = zen_bg
            pal.chart_bar = zen_bg
            pal.border_strong = zen_bg
        end
    end

    return pal
end

function Theme.statusStyle(status_key, pal)
    pal = pal or Theme.palette()
    if not pal.is_color then
        return {
            bg = pal.badge_bg,
            fg = pal.badge_fg,
            border = pal.badge_border,
        }
    end
    local dark = pal.is_night
    local styles = {
        reading = { bg = dark and "#1C3448" or "#E8F5FD", fg = dark and "#7AC8FF" or "#0B6FB8", border = "#1D9BF0" },
        read = { bg = dark and "#153629" or "#E6F7EE", fg = dark and "#6CE0A6" or "#0D7A43", border = "#19A962" },
        want_to_read = { bg = dark and "#3B2F12" or "#FFF6DE", fg = dark and "#FFD166" or "#996A00", border = "#E5A100" },
        rereading = { bg = dark and "#2F2245" or "#F2ECFC", fg = dark and "#C9A7FF" or "#6B3FC4", border = "#8B5CF6" },
        abandoned = { bg = dark and "#3D1F23" or "#FDECEC", fg = dark and "#FF9BA3" or "#B4232E", border = "#D93844" },
    }
    local s = styles[status_key]
    if not s then
        return {
            bg = pal.badge_bg,
            fg = pal.badge_fg,
            border = pal.badge_border,
        }
    end
    return {
        bg = Blitbuffer.colorFromString(s.bg),
        fg = Blitbuffer.colorFromString(s.fg),
        border = Blitbuffer.colorFromString(s.border),
    }
end

function Theme.metrics()
    local sw = Screen:getWidth()
    local sh = Screen:getHeight()
    local s = Theme.s
    local card_w = math.floor(math.min(sw * 0.90, s(520)))
    local thumb_w = s(52)
    local thumb_h = math.floor(thumb_w * 1.48)
    local detail_cover_w = s(112)
    local detail_cover_h = math.floor(detail_cover_w * 1.48)
    return {
        screen_w = sw,
        screen_h = sh,
        pad = s(14),
        pad_sm = Size.padding.default,
        card_w = card_w,
        titlebar_h = s(58),
        toolbar_h = s(52),
        nav_h = s(72),
        touch_min = s(44),
        radius = s(8),
        radius_card = s(12),
        radius_pill = s(8),
        border_thin = math.max(1, s(1)),
        border_card = math.max(2, s(2)),
        gap_xs = s(4),
        gap_sm = s(8),
        gap_md = s(12),
        gap_lg = s(18),
        thumb_w = thumb_w,
        thumb_h = thumb_h,
        detail_cover_w = detail_cover_w,
        detail_cover_h = detail_cover_h,
        avatar_sz = s(64),
        bar_h = s(8),
        bar_h_lg = s(12),
        chart_h = s(128),
    }
end

function Theme.face(role)
    if role == "title" then
        return Font:getFace("cfont", 24)
    elseif role == "heading" then
        return Font:getFace("cfont", 20)
    elseif role == "body" then
        return Font:getFace("smallinfofont", 18)
    elseif role == "small" then
        return Font:getFace("smallinfofont", 16)
    elseif role == "tiny" then
        return Font:getFace("xx_smallinfofont", 13)
    elseif role == "nav" then
        return Font:getFace("xx_smallinfofont", 13)
    end
    return Font:getFace("smallinfofont", 16)
end

return Theme
