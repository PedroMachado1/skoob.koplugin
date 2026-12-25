local Blitbuffer = require("ffi/blitbuffer")
local ImageWidget = require("ui/widget/imagewidget")
local RenderText = require("ui/rendertext")

local Theme = require("skoob_theme")

local Canvas = {}

local MAX_COVER_CACHE = 24
local icon_cache = {}
local cover_cache = {}
local cover_order = {}

local function pluginDir()
    local src = debug and debug.getinfo and debug.getinfo(1, "S")
    if src and type(src.source) == "string" and src.source:sub(1, 1) == "@" then
        return src.source:sub(2):match("^(.*)/[^/]+$")
    end
    return nil
end

local PLUGIN_DIR = pluginDir()

local function isColor8(color)
    if Blitbuffer and type(Blitbuffer.isColor8) == "function" then
        local ok, res = pcall(Blitbuffer.isColor8, color)
        if ok then
            return res
        end
    end
    return false
end

local function paintFn(bb, color, name8, name32)
    if isColor8(color) and bb[name8] then
        return bb[name8]
    end
    return bb[name32] or bb[name8]
end

local function freeWidget(w)
    if w and type(w.free) == "function" then
        pcall(function() w:free() end)
    end
end

function Canvas.clearCache()
    for _k, w in pairs(icon_cache) do
        freeWidget(w)
    end
    for _k, w in pairs(cover_cache) do
        freeWidget(w)
    end
    icon_cache = {}
    cover_cache = {}
    cover_order = {}
end

function Canvas.coverCacheCount()
    return #cover_order
end

function Canvas.fixUtf8(text, fallback)
    if type(text) ~= "string" then
        return fallback or ""
    end
    local out = {}
    local i = 1
    local len = #text
    while i <= len do
        local b = text:byte(i)
        local n = 0
        if b < 0x80 then
            n = 1
        elseif b >= 0xC2 and b <= 0xDF then
            if i + 1 <= len then
                local b2 = text:byte(i + 1)
                if b2 >= 0x80 and b2 <= 0xBF then n = 2 end
            end
        elseif b >= 0xE0 and b <= 0xEF then
            if i + 2 <= len then
                local b2, b3 = text:byte(i + 1), text:byte(i + 2)
                if b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF then n = 3 end
            end
        elseif b >= 0xF0 and b <= 0xF4 then
            if i + 3 <= len then
                local b2, b3, b4 = text:byte(i + 1), text:byte(i + 2), text:byte(i + 3)
                if b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF and b4 >= 0x80 and b4 <= 0xBF then
                    n = 4
                end
            end
        end
        if n > 0 then
            out[#out + 1] = text:sub(i, i + n - 1)
            i = i + n
        else
            i = i + 1
        end
    end
    local cleaned = table.concat(out)
    if cleaned == "" and fallback ~= nil then
        return fallback
    end
    return cleaned
end

local function utf8Chars(text)
    local chars = {}
    local clean = Canvas.fixUtf8(tostring(text or ""), "")
    for ch in clean:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        chars[#chars + 1] = ch
    end
    return chars
end

function Canvas.utf8Sub(text, max_chars)
    local chars = utf8Chars(text)
    if max_chars == nil or max_chars >= #chars then
        return table.concat(chars)
    end
    if max_chars <= 0 then
        return ""
    end
    return table.concat(chars, "", 1, max_chars)
end

function Canvas.utf8First(text, fallback)
    local chars = utf8Chars(text)
    return chars[1] or fallback or ""
end

function Canvas.utf8Len(text)
    return #utf8Chars(text)
end

function Canvas.textSize(text, face, max_w, bold)
    local clean = Canvas.fixUtf8(tostring(text or ""), "")
    if clean == "" then
        return { w = 0, h = face and face.size or Theme.s(16) }
    end
    local limit = (max_w and max_w > 0) and max_w or 9999
    local ok, sz = pcall(function()
        return RenderText:sizeUtf8Text(0, limit, face, clean, true, bold == true)
    end)
    if ok and sz then
        return { w = sz.x or 0, h = sz.y or (face and face.size or Theme.s(16)) }
    end
    return { w = #clean * math.floor((face and face.size or 16) * 0.55), h = face and face.size or Theme.s(16) }
end

function Canvas.ellipsize(text, max_w, face, bold)
    local clean = Canvas.fixUtf8(tostring(text or ""), "")
    if clean == "" then
        return clean
    end
    if not max_w or max_w <= 0 then
        return ""
    end
    if Canvas.textSize(clean, face, 9999, bold).w <= max_w then
        return clean
    end
    local chars = utf8Chars(clean)
    local ell = "…"
    local lo, hi = 0, #chars
    local best = ""
    while lo <= hi do
        local mid = math.floor((lo + hi) / 2)
        local cand = table.concat(chars, "", 1, mid) .. ell
        if Canvas.textSize(cand, face, 9999, bold).w <= max_w then
            best = cand
            lo = mid + 1
        else
            hi = mid - 1
        end
    end
    if best == "" then
        return ell
    end
    return best
end

function Canvas.wrapLines(text, max_w, face, max_lines, bold)
    local clean = Canvas.fixUtf8(tostring(text or ""), "")
    if clean == "" or not max_w or max_w <= 0 then
        return {}
    end
    local lines = {}
    local limit = max_lines or 999
    local paragraphs = {}
    for paragraph in (clean .. "\n"):gmatch("([^\n]*)\n") do
        paragraphs[#paragraphs + 1] = paragraph
    end
    for p_idx, paragraph in ipairs(paragraphs) do
        local trimmed = paragraph:gsub("^%s+", ""):gsub("%s+$", "")
        if trimmed == "" then
            if #lines > 0 and #lines < limit then
                lines[#lines + 1] = ""
            end
        else
            local cur = ""
            for word in trimmed:gmatch("%S+") do
                local cand = cur == "" and word or (cur .. " " .. word)
                if Canvas.textSize(cand, face, 9999, bold).w <= max_w then
                    cur = cand
                else
                    if cur ~= "" then
                        lines[#lines + 1] = cur
                        if #lines >= limit then
                            lines[limit] = Canvas.ellipsize(lines[limit] .. " " .. word, max_w, face, bold)
                            return lines
                        end
                    end
                    if Canvas.textSize(word, face, 9999, bold).w > max_w then
                        cur = Canvas.ellipsize(word, max_w, face, bold)
                    else
                        cur = word
                    end
                end
            end
            if cur ~= "" then
                lines[#lines + 1] = cur
                if #lines >= limit then
                    local has_more = false
                    for j = p_idx + 1, #paragraphs do
                        if paragraphs[j]:match("%S") then
                            has_more = true
                            break
                        end
                    end
                    if has_more then
                        lines[limit] = Canvas.ellipsize(lines[limit] .. " …", max_w, face, bold)
                    end
                    return lines
                end
            end
        end
    end
    return lines
end

function Canvas.rect(bb, x, y, w, h, color)
    if not bb or w <= 0 or h <= 0 then
        return
    end
    color = color or Blitbuffer.COLOR_WHITE
    local fn = paintFn(bb, color, "paintRect", "paintRectRGB32")
    if fn then
        fn(bb, math.floor(x), math.floor(y), math.floor(w), math.floor(h), color)
    end
end

function Canvas.roundedRect(bb, x, y, w, h, color, radius)
    if not bb or w <= 0 or h <= 0 then
        return
    end
    x, y, w, h = math.floor(x), math.floor(y), math.floor(w), math.floor(h)
    radius = math.max(0, math.floor(radius or 0))
    if radius <= 0 then
        Canvas.rect(bb, x, y, w, h, color)
        return
    end
    color = color or Blitbuffer.COLOR_WHITE
    local fn = paintFn(bb, color, "paintRoundedRect", "paintRoundedRectRGB32")
    if fn then
        local ok = pcall(fn, bb, x, y, w, h, color, radius)
        if ok then return end
        ok = pcall(fn, bb, x, y, w, h, radius, color)
        if ok then return end
    end
    Canvas.rect(bb, x, y, w, h, color)
end

function Canvas.box(bb, x, y, w, h, opts)
    opts = opts or {}
    local bg = opts.background
    local radius = opts.radius or 0
    if opts.border == false then
        if bg then
            Canvas.roundedRect(bb, x, y, w, h, bg, radius)
        end
        return
    end
    local bsize = math.max(1, math.floor(opts.border_size or 1))
    local bcolor = opts.border_color or Blitbuffer.COLOR_BLACK
    if radius > 0 and bg and paintFn(bb, bcolor, "paintRoundedRect", "paintRoundedRectRGB32") then
        Canvas.roundedRect(bb, x, y, w, h, bcolor, radius)
        if w > bsize * 2 and h > bsize * 2 then
            Canvas.roundedRect(bb, x + bsize, y + bsize, w - bsize * 2, h - bsize * 2, bg, math.max(0, radius - bsize))
        end
        return
    end
    if bg then
        Canvas.rect(bb, x, y, w, h, bg)
    end
    local fn = paintFn(bb, bcolor, "paintBorder", "paintBorderRGB32")
    if fn then
        local ok = pcall(fn, bb, math.floor(x), math.floor(y), math.floor(w), math.floor(h), bsize, bcolor, radius > 0 and radius or nil, 1)
        if ok then return end
    end
    Canvas.rect(bb, x, y, w, bsize, bcolor)
    Canvas.rect(bb, x, y + h - bsize, w, bsize, bcolor)
    Canvas.rect(bb, x, y, bsize, h, bcolor)
    Canvas.rect(bb, x + w - bsize, y, bsize, h, bcolor)
end

function Canvas.divider(bb, x, y, w, color, thickness)
    Canvas.rect(bb, x, y, w, math.max(1, thickness or 1), color or Blitbuffer.COLOR_LIGHT_GRAY or Blitbuffer.COLOR_GRAY)
end

function Canvas.progressBar(bb, x, y, w, h, pct, track_color, fill_color)
    local clamped = math.max(0, math.min(1, tonumber(pct) or 0))
    local r = math.floor(h / 2)
    Canvas.roundedRect(bb, x, y, w, h, track_color, r)
    local fw = math.floor(w * clamped + 0.5)
    if fw > 0 then
        Canvas.roundedRect(bb, x, y, math.max(math.min(w, h), fw), h, fill_color, r)
    end
end

function Canvas.text(bb, text, x, y, face, color, opts)
    opts = opts or {}
    local str = tostring(text or "")
    if opts.max_w and opts.max_w > 0 then
        str = Canvas.ellipsize(str, opts.max_w, face, opts.bold)
    else
        str = Canvas.fixUtf8(str, "")
    end
    if str == "" then
        return 0
    end
    local ok, adv = pcall(function()
        return RenderText:renderUtf8Text(bb, math.floor(x), math.floor(y), face, str, true, opts.bold == true, color)
    end)
    return (ok and tonumber(adv)) or Canvas.textSize(str, face, opts.max_w, opts.bold).w
end

function Canvas.vcenterText(bb, text, x, y, max_w, h, face, color, opts)
    opts = opts or {}
    local str = max_w and max_w > 0 and Canvas.ellipsize(text, max_w, face, opts.bold) or Canvas.fixUtf8(tostring(text or ""), "")
    local sz = Canvas.textSize(str, face, max_w, opts.bold)
    local face_h = (face and (face.bb_size or face.size)) or sz.h
    local baseline = math.floor(y + h / 2 + face_h * 0.34)
    Canvas.text(bb, str, x, baseline, face, color, { bold = opts.bold })
    return sz
end

function Canvas.centerText(bb, text, x, y, w, h, face, color, opts)
    opts = opts or {}
    local str = Canvas.ellipsize(text, w, face, opts.bold)
    local sz = Canvas.textSize(str, face, w, opts.bold)
    local tx = x + math.max(0, math.floor((w - sz.w) / 2))
    local face_h = (face and (face.bb_size or face.size)) or sz.h
    local baseline = math.floor(y + h / 2 + face_h * 0.34)
    Canvas.text(bb, str, tx, baseline, face, color, { bold = opts.bold })
    return sz
end

function Canvas.textBox(bb, text, x, y, w, max_lines, line_h, face, color, opts)
    opts = opts or {}
    local lines = Canvas.wrapLines(text, w, face, max_lines, opts.bold)
    local lh = line_h or math.floor(((face and face.size) or Theme.s(16)) * 1.32)
    for i, line in ipairs(lines) do
        local ly = y + (i - 1) * lh
        if opts.align == "center" then
            Canvas.centerText(bb, line, x, ly, w, lh, face, color, opts)
        else
            Canvas.vcenterText(bb, line, x, ly, w, lh, face, color, opts)
        end
    end
    return #lines * lh
end

local function invertIconBB(img)
    if not img then
        return false
    end
    if type(img._render) == "function" then
        pcall(function() img:_render() end)
    end
    local ibb = img._bb
    if not ibb then
        return false
    end
    local ok = pcall(function()
        local out = type(ibb.copy) == "function" and ibb:copy() or ibb
        if img._is_straight_alpha and type(out.invertRect) == "function" then
            out:invertRect(0, 0, out:getWidth(), out:getHeight())
        elseif type(out.getPixel) == "function" and type(out.setPixel) == "function" then
            for py = 0, out:getHeight() - 1 do
                for px = 0, out:getWidth() - 1 do
                    local c = out:getPixel(px, py):getColorRGB32()
                    out:setPixel(px, py, Blitbuffer.ColorRGB32(c.alpha - c.r, c.alpha - c.g, c.alpha - c.b, c.alpha))
                end
            end
        else
            error("no invert method")
        end
        if out ~= ibb and img._bb_disposable and type(ibb.free) == "function" then
            pcall(function() ibb:free() end)
        end
        img._bb = out
        img._bb_disposable = (out ~= ibb)
    end)
    return ok
end

function Canvas.icon(bb, name, x, y, size, opts)
    opts = opts or {}
    if not PLUGIN_DIR or not name or name == "" then
        return false
    end
    local path = PLUGIN_DIR .. "/icons/" .. tostring(name) .. ".svg"
    local pal = opts.pal or Theme.palette()
    local invert = opts.invert
    if invert == nil then
        invert = (pal.is_night == true and pal.is_color == true)
    end
    local sz = math.max(8, math.floor(size))
    local key = path .. ":" .. tostring(sz) .. ":" .. tostring(invert)
    local img = icon_cache[key]
    if img == nil then
        local ok, created = pcall(function()
            return ImageWidget:new({
                file = path,
                width = sz,
                height = sz,
                scale_factor = 0,
                is_icon = true,
                alpha = true,
                original_in_nightmode = not invert,
            })
        end)
        if not ok or created == nil then
            return false
        end
        if invert then
            invertIconBB(created)
        end
        icon_cache[key] = created
        img = created
    end
    if type(img.paintTo) ~= "function" then
        return false
    end
    local pok = pcall(function()
        img:paintTo(bb, math.floor(x), math.floor(y))
    end)
    return pok
end

local function touchCoverKey(key)
    for idx, k in ipairs(cover_order) do
        if k == key then
            table.remove(cover_order, idx)
            break
        end
    end
    cover_order[#cover_order + 1] = key
    while #cover_order > MAX_COVER_CACHE do
        local oldest = table.remove(cover_order, 1)
        if cover_cache[oldest] then
            freeWidget(cover_cache[oldest])
            cover_cache[oldest] = nil
        end
    end
end

function Canvas.cover(bb, path, image, title, x, y, w, h, pal, opts)
    opts = opts or {}
    pal = pal or Theme.palette()
    local radius = opts.radius or Theme.s(6)
    local painted = false

    if type(path) == "string" and path ~= "" then
        local key = path .. ":" .. tostring(math.floor(w)) .. "x" .. tostring(math.floor(h))
        local img = cover_cache[key]
        if img == nil then
            local ok, created = pcall(function()
                return ImageWidget:new({
                    file = path,
                    width = math.floor(w),
                    height = math.floor(h),
                    scale_factor = 0,
                    original_in_nightmode = true,
                    is_icon = false,
                })
            end)
            if ok and created ~= nil then
                cover_cache[key] = created
                touchCoverKey(key)
                img = created
            end
        else
            touchCoverKey(key)
        end
        if img and type(img.paintTo) == "function" then
            painted = pcall(function() img:paintTo(bb, math.floor(x), math.floor(y)) end)
        end
    elseif image then
        local ok, img = pcall(function()
            return ImageWidget:new({
                image = image,
                image_disposable = false,
                width = math.floor(w),
                height = math.floor(h),
                scale_factor = 0,
                original_in_nightmode = true,
                is_icon = false,
            })
        end)
        if ok and img and type(img.paintTo) == "function" then
            painted = pcall(function() img:paintTo(bb, math.floor(x), math.floor(y)) end)
            freeWidget(img)
        end
    end

    if not painted then
        Canvas.box(bb, x, y, w, h, {
            background = pal.surface_alt,
            border_color = pal.border,
            border_size = 1,
            radius = radius,
        })
        local clean = Canvas.fixUtf8(tostring(title or "S"), "S")
        local initial = (utf8Chars(clean)[1] or "S"):upper()
        Canvas.centerText(bb, initial, x, y, w, h, Theme.face("title"), pal.ink, { bold = true })
    else
        Canvas.box(bb, x, y, w, h, {
            background = nil,
            border_color = pal.border,
            border_size = 1,
            radius = 0,
        })
    end
end

function Canvas.avatar(bb, path, name, x, y, size, pal)
    pal = pal or Theme.palette()
    local sz = math.floor(size)
    local ix, iy = math.floor(x), math.floor(y)
    local r = math.floor(sz / 2)
    local painted = false
    if type(path) == "string" and path ~= "" then
        local key = "avatar:" .. path .. ":" .. tostring(sz)
        local img = cover_cache[key]
        if img == nil then
            local ok, created = pcall(function()
                return ImageWidget:new({
                    file = path,
                    width = sz,
                    height = sz,
                    scale_factor = 0,
                    original_in_nightmode = true,
                    is_icon = false,
                })
            end)
            if ok and created ~= nil then
                cover_cache[key] = created
                touchCoverKey(key)
                img = created
            end
        else
            touchCoverKey(key)
        end
        if img and type(img.paintTo) == "function" then
            Canvas.rect(bb, ix, iy, sz, sz, pal.bg)
            painted = pcall(function() img:paintTo(bb, ix, iy) end)
        end
    end
    if not painted then
        Canvas.box(bb, ix, iy, sz, sz, {
            background = pal.button_bg,
            border = false,
            radius = r,
        })
        local initial = (utf8Chars(tostring(name or "S"))[1] or "S"):upper()
        Canvas.centerText(bb, initial, ix, iy, sz, sz, Theme.face("title"), pal.button_text, { bold = true })
    else
        -- Clip the four square corners outside the circle using background scanlines
        local rf = sz / 2
        for row = 0, sz - 1 do
            local dy = (row + 0.5) - rf
            local inside_sq = rf * rf - dy * dy
            local half_w = inside_sq > 0 and math.sqrt(inside_sq) or 0
            local left_cut = math.floor(rf - half_w + 0.5)
            local right_x = ix + math.floor(rf + half_w + 0.5)
            local right_cut = (ix + sz) - right_x
            if left_cut > 0 then
                Canvas.rect(bb, ix, iy + row, left_cut, 1, pal.bg)
            end
            if right_cut > 0 then
                Canvas.rect(bb, right_x, iy + row, right_cut, 1, pal.bg)
            end
        end
        Canvas.box(bb, ix, iy, sz, sz, {
            background = nil,
            border_color = pal.border,
            border_size = 2,
            radius = r,
        })
    end
end

function Canvas.pillWidth(label, opts)
    opts = opts or {}
    local face = opts.face or Theme.face("small")
    local bold = opts.bold ~= false
    local text_str = tostring(label or "")
    local icon_sz = opts.icon and (opts.icon_size or Theme.s(18)) or 0
    if text_str == "" then
        return math.max(Theme.s(36), icon_sz + Theme.s(20))
    end
    local gap = opts.icon and Theme.s(6) or 0
    local pad_l = opts.pad_l or Theme.s(12)
    local pad_r = opts.pad_r or Theme.s(12)
    local text_w = Canvas.textSize(text_str, face, 9999, bold).w
    return pad_l + icon_sz + gap + text_w + pad_r + Theme.s(4)
end

function Canvas.pill(bb, x, y, w, h, label, opts)
    opts = opts or {}
    local pal = opts.pal or Theme.palette()
    local active = opts.active == true
    local bg = opts.bg or (active and pal.button_bg or pal.bg)
    local fg = opts.fg or (active and pal.button_text or pal.ink)
    local border = opts.border or (active and pal.button_bg or pal.border)
    local radius = opts.radius or math.floor(h / 2)
    local face = opts.face or Theme.face("small")
    local bold = opts.bold ~= false

    Canvas.box(bb, x, y, w, h, {
        background = bg,
        border = true,
        border_color = border,
        border_size = opts.border_size or 1,
        radius = radius,
    })

    local icon_sz = opts.icon_size or Theme.s(18)
    local text_str = tostring(label or "")
    local pad_l = opts.pad_l or (text_str == "" and Theme.s(8) or Theme.s(12))
    local pad_r = opts.pad_r or (text_str == "" and Theme.s(8) or Theme.s(12))
    local gap = (opts.icon and text_str ~= "") and Theme.s(6) or 0
    local text_sz = text_str ~= "" and Canvas.textSize(text_str, face, 9999, bold) or { w = 0, h = 0 }
    local icon_w = opts.icon and icon_sz or 0
    local total_w = icon_w + gap + text_sz.w
    local sx
    if text_str == "" then
        sx = x + math.floor((w - icon_w) / 2)
    else
        local inner_w = math.max(10, w - pad_l - pad_r)
        sx = x + pad_l + math.max(0, math.floor((inner_w - total_w) / 2))
    end

    if opts.icon then
        local inv = opts.invert_icon
        if inv == nil then
            if pal.is_color and pal.is_night then
                inv = true
            else
                inv = active and (not pal.is_night) or ((not active) and pal.is_night)
            end
        end
        local iy = y + math.floor((h - icon_sz) / 2)
        if not Canvas.icon(bb, opts.icon, sx, iy, icon_sz, { pal = pal, invert = inv }) then
            icon_w = 0
            gap = 0
        end
    end

    if text_str ~= "" then
        local tx = sx + icon_w + gap
        local avail = math.max(10, x + w - tx - pad_r)
        if icon_w == 0 then
            Canvas.centerText(bb, text_str, x + pad_l, y, math.max(10, w - pad_l - pad_r), h, face, fg, { bold = bold })
        else
            Canvas.vcenterText(bb, text_str, tx, y, avail, h, face, fg, { bold = bold })
        end
    end
end

function Canvas.circleButton(bb, cx, cy, r, opts)
    opts = opts or {}
    local pal = opts.pal or Theme.palette()
    local active = opts.active == true
    local d = r * 2
    local x, y = cx - r, cy - r
    local bg = opts.bg or (active and pal.button_bg or pal.bg)
    local fg = opts.fg or (active and pal.button_text or pal.ink)
    local border = opts.border or (active and pal.button_bg or pal.border)

    Canvas.box(bb, x, y, d, d, {
        background = bg,
        border = true,
        border_color = border,
        border_size = opts.border_size or 2,
        radius = r,
    })

    local icon_sz = opts.icon_size or math.floor(r * 0.92)
    local inv = (pal.is_color and pal.is_night) and true or (active and (not pal.is_night) or ((not active) and pal.is_night))
    local drew_icon = opts.icon and Canvas.icon(bb, opts.icon, cx - math.floor(icon_sz / 2), cy - math.floor(icon_sz / 2), icon_sz, { pal = pal, invert = inv })
    if not drew_icon then
        local glyph = opts.fallback or (opts.label and Canvas.utf8First(opts.label, "•")) or "•"
        Canvas.centerText(bb, glyph, x, y, d, d, Theme.face("body"), fg, { bold = true })
    end

    if opts.label and opts.label ~= "" then
        local lw = opts.label_w or (d + Theme.s(28))
        Canvas.centerText(bb, opts.label, cx - math.floor(lw / 2), y + d + Theme.s(4), lw, Theme.s(20), Theme.face("tiny"), pal.ink, { bold = opts.label_bold == true })
    end
end

function Canvas.toggleSwitch(bb, x, y, w, h, enabled, pal)
    pal = pal or Theme.palette()
    local r = math.floor(h / 2)
    local bg = enabled and pal.button_bg or pal.bg
    local border = enabled and pal.button_bg or pal.border
    local knob_color = enabled and pal.button_text or pal.ink
    Canvas.box(bb, x, y, w, h, {
        background = bg,
        border_color = border,
        border_size = 2,
        radius = r,
    })
    local pad = math.max(3, Theme.s(3))
    local knob_d = math.max(6, h - pad * 2)
    local kx = enabled and (x + w - pad - knob_d) or (x + pad)
    Canvas.roundedRect(bb, kx, y + pad, knob_d, knob_d, knob_color, math.floor(knob_d / 2))
end

function Canvas.starsText(rating)
    local r = math.floor((tonumber(rating) or 0) + 0.5)
    if r < 0 then r = 0 end
    if r > 5 then r = 5 end
    local out = {}
    for i = 1, 5 do
        out[i] = i <= r and "★" or "☆"
    end
    return table.concat(out, " ")
end

function Canvas.clearHits(view)
    view.hitboxes = {}
end

function Canvas.hit(view, x, y, w, h, callback, id, opts)
    if not view then
        return
    end
    opts = opts or {}
    view.hitboxes = view.hitboxes or {}
    view.hitboxes[#view.hitboxes + 1] = {
        x = math.floor(x),
        y = math.floor(y),
        w = math.floor(w),
        h = math.floor(h),
        callback = callback,
        on_hold = opts.on_hold,
        id = id,
        kind = opts.kind,
    }
end

function Canvas.findHit(view, px, py, is_hold)
    local boxes = view and view.hitboxes or nil
    if not boxes or not px or not py then
        return nil
    end
    for i = #boxes, 1, -1 do
        local b = boxes[i]
        if px >= b.x and px < b.x + b.w and py >= b.y and py < b.y + b.h then
            if is_hold then
                if b.on_hold then
                    return b
                end
            elseif b.callback then
                return b
            end
        end
    end
    return nil
end

return Canvas
