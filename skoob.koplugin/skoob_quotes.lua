local I18n = require("skoob_i18n")

local _ = I18n._
local T = I18n.T

local Quotes = {}

local DEFAULT_COLOR = "#0372C6"

local COLORS = {
    { key = "BLUE", hex = "#0372C6", label_key = "Blue" },
    { key = "YELLOW", hex = "#D19C00", label_key = "Yellow" },
    { key = "PINK", hex = "#D9005C", label_key = "Pink" },
    { key = "PURPLE", hex = "#6430F7", label_key = "Purple" },
    { key = "ORANGE", hex = "#CC5802", label_key = "Orange" },
    { key = "GREEN", hex = "#00825D", label_key = "Green" },
    { key = "DARK_GRAY", hex = "#536471", label_key = "Dark gray" },
}

local VALID_COLORS = {}
for _i, c in ipairs(COLORS) do
    VALID_COLORS[c.hex:upper()] = c
end

local KOREADER_COLOR_MAP = {
    blue = "#0372C6",
    cyan = "#0372C6",
    yellow = "#D19C00",
    red = "#D9005C",
    pink = "#D9005C",
    purple = "#6430F7",
    orange = "#CC5802",
    green = "#00825D",
    olive = "#00825D",
    gray = "#536471",
    grey = "#536471",
    dark_gray = "#536471",
}

Quotes.COLORS = COLORS
Quotes.DEFAULT_COLOR = DEFAULT_COLOR

local function trim(text)
    if type(text) ~= "string" then
        return ""
    end
    return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

function Quotes.normalizeText(text)
    if type(text) ~= "string" then
        return ""
    end
    return trim(text:gsub("\r\n", "\n"):gsub("\r", "\n"))
end

local function normalizeForHash(text)
    local norm = Quotes.normalizeText(text):lower():gsub("%s+", " ")
    return norm
end

-- Pure-Lua 32-bit FNV-1a hex hash (safe on LuaJIT and 32-bit Kindle).
function Quotes.hashText(text)
    local s = normalizeForHash(text)
    if s == "" then
        return nil
    end
    local ok_bit, bit = pcall(require, "bit")
    if ok_bit and bit and bit.bxor and bit.tohex then
        local h = 2166136261
        for i = 1, #s do
            h = bit.bxor(h, s:byte(i))
            -- 16777619 * h mod 2^32 using shifts to stay exact in 32-bit signed
            local h1 = bit.lshift(h, 1)
            local h4 = bit.lshift(h, 4)
            local h7 = bit.lshift(h, 7)
            local h8 = bit.lshift(h, 8)
            local h24 = bit.lshift(h, 24)
            h = bit.tobit(h + h1 + h4 + h7 + h8 + h24)
        end
        return bit.tohex(h, 8)
    end
    -- Pure arithmetic fallback (DJB2 mod 2^32)
    local h = 5381
    for i = 1, #s do
        h = (h * 33 + s:byte(i)) % 4294967296
    end
    return string.format("%08x", h)
end

function Quotes.isValidColor(hex)
    if type(hex) ~= "string" then
        return false
    end
    return VALID_COLORS[hex:upper()] ~= nil
end

function Quotes.normalizeColor(hex, fallback)
    if type(hex) == "string" then
        local upper = hex:upper()
        if VALID_COLORS[upper] ~= nil then
            return VALID_COLORS[upper].hex
        end
    end
    if type(fallback) == "string" and VALID_COLORS[fallback:upper()] ~= nil then
        return VALID_COLORS[fallback:upper()].hex
    end
    return DEFAULT_COLOR
end

function Quotes.colorLabel(hex)
    if type(hex) == "string" then
        local entry = VALID_COLORS[hex:upper()]
        if entry then
            return _(entry.label_key)
        end
    end
    return _("Blue")
end

function Quotes.mapColor(koreader_color, fallback)
    local fb = Quotes.normalizeColor(fallback, DEFAULT_COLOR)
    if type(koreader_color) ~= "string" or koreader_color == "" then
        return fb
    end
    local key = trim(koreader_color):lower()
    if VALID_COLORS[key:upper()] ~= nil then
        return VALID_COLORS[key:upper()].hex
    end
    return KOREADER_COLOR_MAP[key] or fb
end

function Quotes.formatLocation(item)
    if type(item) ~= "table" then
        return nil
    end
    local parts = {}
    local pageno = tonumber(item.pageno)
    if pageno == nil and type(item.page) == "number" then
        pageno = item.page
    end
    if pageno ~= nil and pageno > 0 then
        parts[#parts + 1] = T(_("p. %1"), tostring(math.floor(pageno)))
    end
    local chapter = trim(item.chapter)
    if chapter ~= "" then
        parts[#parts + 1] = chapter
    end
    if #parts == 0 then
        return nil
    end
    return table.concat(parts, " • ")
end

function Quotes.buildDescription(note, item, include_location)
    local clean_note = Quotes.normalizeText(note)
    if not include_location then
        return clean_note
    end
    local loc = Quotes.formatLocation(item)
    if not loc or loc == "" then
        return clean_note
    end
    if clean_note ~= "" then
        return clean_note .. " (" .. loc .. ")"
    end
    return loc
end

function Quotes.normalizeAnnotation(item, default_color)
    if type(item) ~= "table" then
        return nil
    end
    if item.is_tmp == true then
        return nil
    end
    local text = Quotes.normalizeText(item.text)
    if text == "" then
        return nil
    end
    local key = Quotes.hashText(text)
    if not key then
        return nil
    end
    local note = Quotes.normalizeText(item.note)
    local raw_color = type(item.color) == "string" and item.color or nil
    local pageno = tonumber(item.pageno)
    if pageno == nil and type(item.page) == "number" then
        pageno = item.page
    end
    return {
        key = key,
        text = text,
        note = note,
        raw_color = raw_color,
        color = Quotes.mapColor(raw_color, default_color),
        pageno = pageno and math.floor(pageno) or nil,
        chapter = trim(item.chapter) ~= "" and trim(item.chapter) or nil,
        datetime = trim(item.datetime) ~= "" and trim(item.datetime) or nil,
        drawer = type(item.drawer) == "string" and item.drawer or nil,
    }
end

local function readAnnotationsFromSidecar(doc_path, doc_settings_mod)
    if type(doc_path) ~= "string" or doc_path == "" then
        return nil
    end
    local ds_mod = doc_settings_mod
    if ds_mod == nil then
        local ok, mod = pcall(require, "docsettings")
        if not ok or type(mod) ~= "table" or type(mod.open) ~= "function" then
            return nil
        end
        ds_mod = mod
    end
    local ok_open, ds = pcall(ds_mod.open, ds_mod, doc_path)
    if not ok_open or ds == nil or type(ds.readSetting) ~= "function" then
        return nil
    end
    local ok_read, ann = pcall(ds.readSetting, ds, "annotations")
    if ok_read and type(ann) == "table" then
        return ann
    end
    return nil
end

function Quotes.extractLocalHighlights(opts)
    opts = type(opts) == "table" and opts or {}
    local raw = nil
    if type(opts.annotations) == "table" then
        raw = opts.annotations
    elseif opts.ui and opts.ui.annotation and type(opts.ui.annotation.annotations) == "table" then
        raw = opts.ui.annotation.annotations
    elseif opts.doc_settings and type(opts.doc_settings.readSetting) == "function" then
        local ok, ann = pcall(opts.doc_settings.readSetting, opts.doc_settings, "annotations")
        if ok and type(ann) == "table" then
            raw = ann
        end
    end
    if raw == nil and type(opts.doc_path) == "string" and opts.doc_path ~= "" then
        raw = readAnnotationsFromSidecar(opts.doc_path, opts.doc_settings_mod)
    end
    if type(raw) ~= "table" then
        return {}
    end

    local default_color = opts.default_color or DEFAULT_COLOR
    local keys = {}
    for k in pairs(raw) do
        if type(k) == "number" then
            keys[#keys + 1] = k
        end
    end
    table.sort(keys)
    local candidates = {}
    for _i, k in ipairs(keys) do
        local norm = Quotes.normalizeAnnotation(raw[k], default_color)
        if norm then
            candidates[#candidates + 1] = norm
        end
    end

    table.sort(candidates, function(a, b)
        local pa = a.pageno or math.huge
        local pb = b.pageno or math.huge
        if pa ~= pb then
            return pa < pb
        end
        local da = a.datetime or ""
        local db = b.datetime or ""
        return da < db
    end)

    local out = {}
    local seen = {}
    for _i, norm in ipairs(candidates) do
        if not seen[norm.key] then
            seen[norm.key] = true
            out[#out + 1] = norm
        end
    end

    return out
end

function Quotes.normalizeRemoteQuote(item)
    if type(item) ~= "table" then
        return nil
    end
    local id = item.id or item.id_feed_book_options or item.feed_id
    if id == nil or tostring(id) == "" then
        return nil
    end
    local user = type(item.user) == "table" and item.user or {}
    local title = Quotes.normalizeText(item.title)
    local description = Quotes.normalizeText(item.text or item.description)
    local raw_uid = (user.id ~= nil and user.id) or item.user_id
    local is_my_profile = nil
    if type(user.is_my_profile) == "boolean" then
        is_my_profile = user.is_my_profile
    elseif type(item.is_my_profile) == "boolean" then
        is_my_profile = item.is_my_profile
    end
    return {
        id = tostring(id),
        edition_id = tonumber(item.editionId or item.edition_id),
        title = title,
        description = description,
        color = Quotes.normalizeColor(item.color, DEFAULT_COLOR),
        user_id = raw_uid ~= nil and tostring(raw_uid) or nil,
        username = (type(user.username) == "string" and user.username) or (type(item.username) == "string" and item.username) or nil,
        user_name = (type(user.name) == "string" and user.name) or (type(item.user_name) == "string" and item.user_name) or nil,
        is_my_profile = is_my_profile,
        time_since_posted = type(item.time_since_posted) == "string" and item.time_since_posted or nil,
        is_spoiler = item.is_spoiler == true,
        key = Quotes.hashText(title),
    }
end

function Quotes.isOwnQuote(quote, user)
    if type(quote) ~= "table" or type(user) ~= "table" then
        return false
    end
    if quote.is_my_profile == true then
        return true
    end
    if quote.is_my_profile == false then
        return false
    end
    local uid = user.id ~= nil and tostring(user.id) or nil
    if uid and uid ~= "" and quote.user_id and quote.user_id ~= "" then
        return quote.user_id == uid
    end
    local uname = type(user.username) == "string" and trim(user.username):lower() or ""
    if uname ~= "" and type(quote.username) == "string" and trim(quote.username):lower() == uname then
        return true
    end
    return false
end

function Quotes.extractRemoteQuotes(resp)
    local raw_items = nil
    if type(resp) == "table" then
        if type(resp.items) == "table" then
            raw_items = resp.items
        elseif type(resp.quotes) == "table" then
            raw_items = resp.quotes
        elseif resp[1] ~= nil then
            raw_items = resp
        end
    end
    local out = {}
    if type(raw_items) == "table" then
        for _i, item in ipairs(raw_items) do
            local norm = Quotes.normalizeRemoteQuote(item)
            if norm then
                out[#out + 1] = norm
            end
        end
    end
    return out
end

function Quotes.filterUserQuotes(remote_items, user)
    local out = {}
    if type(remote_items) ~= "table" then
        return out
    end
    for _i, item in ipairs(remote_items) do
        if type(item) == "table" then
            local q = (item.key ~= nil and item.id ~= nil) and item or Quotes.normalizeRemoteQuote(item)
            if q and Quotes.isOwnQuote(q, user) then
                out[#out + 1] = q
            end
        end
    end
    return out
end

function Quotes.findMatchingQuote(remote_items, text, user)
    local target_key = Quotes.hashText(text)
    if not target_key or type(remote_items) ~= "table" then
        return nil
    end
    for _i, item in ipairs(remote_items) do
        if type(item) == "table" then
            local q = (item.key ~= nil and item.id ~= nil) and item or Quotes.normalizeRemoteQuote(item)
            if q and q.key == target_key then
                if user == nil or Quotes.isOwnQuote(q, user) then
                    return q
                end
            end
        end
    end
    return nil
end

function Quotes.annotateLocalHighlights(highlights, quote_map, own_remote_quotes)
    local by_key = {}
    if type(own_remote_quotes) == "table" then
        for _i, q in ipairs(own_remote_quotes) do
            if q.key and by_key[q.key] == nil then
                by_key[q.key] = q
            end
        end
    end
    local qmap = type(quote_map) == "table" and quote_map or {}
    local out = {}
    for i, h in ipairs(highlights or {}) do
        local mapped = qmap[h.key]
        local remote = by_key[h.key]
        local skipped = type(mapped) == "table" and mapped.skipped == true
        local pending_delete = type(mapped) == "table" and mapped.pending_delete == true
        local feed_id = (remote and remote.id) or (type(mapped) == "table" and mapped.feed_id) or nil
        local synced = (type(mapped) == "table" and not skipped and not pending_delete) or (remote ~= nil and not pending_delete)
        local pending_offline = type(mapped) == "table" and mapped.pending == true and (remote == nil or pending_delete)
        local entry = {}
        for k, v in pairs(h) do
            entry[k] = v
        end
        entry.synced = synced
        entry.skipped = skipped
        entry.pending = pending_offline
        entry.pending_delete = pending_delete
        entry.feed_id = feed_id
        entry.remote_description = remote and remote.description or nil
        entry.remote_color = remote and remote.color or nil
        out[i] = entry
    end
    return out
end

return Quotes
