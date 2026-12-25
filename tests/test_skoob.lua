package.path = "./skoob.koplugin/?.lua;" .. package.path

local function makeJsonStub()
    return {
        decode = function(str)
            if str == '{"alg":"HS256","typ":"JWT"}' then
                return { alg = "HS256", typ = "JWT" }
            elseif str == '{"alg":"none"}' then
                return { alg = "none" }
            elseif str == '{"exp":9999999999}' then
                return { exp = 9999999999 }
            elseif str == '{"exp":1000}' then
                return { exp = 1000 }
            elseif str == '{"token":"eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJleHAiOjk5OTk5OTk5OTl9.sig","refresh_token":"ref","id":"42"}' then
                return {
                    token = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJleHAiOjk5OTk5OTk5OTl9.sig",
                    refresh_token = "ref",
                    id = "42",
                }
            elseif str == '{"ok":true}' then
                return { ok = true }
            elseif str == '{"items":[{"id":"feed-77","editionId":555,"title":"Frase teste","text":"Nota","color":"#D19C00","user":{"id":"42"}}]}' then
                return {
                    items = {
                        { id = "feed-77", editionId = 555, title = "Frase teste", text = "Nota", color = "#D19C00", user = { id = "42" } },
                    },
                }
            end
            error("unexpected json: " .. tostring(str))
        end,
        encode = function(_tbl)
            return "{}"
        end,
    }
end

package.preload["json"] = makeJsonStub
package.preload["logger"] = function()
    return { warn = function() end, info = function() end, dbg = function() end }
end
package.preload["datastorage"] = function()
    return {
        getSettingsDir = function() return "/tmp" end,
        getDataDir = function() return "/tmp" end,
    }
end
package.preload["luasettings"] = function()
    return { open = function() return {} end }
end
package.preload["socket.http"] = function()
    return { request = function() return 1, 200 end }
end
package.preload["socket.url"] = function()
    return {
        parse = function(u)
            local scheme, host = u:match("^(https?)://([^/:?#]+)")
            return { scheme = scheme, host = host }
        end,
        escape = function(s) return s end,
        unescape = function(s)
            return (tostring(s or ""):gsub("%%(%x%x)", function(h)
                return string.char(tonumber(h, 16))
            end))
        end,
    }
end
package.preload["ltn12"] = function()
    return {
        source = { string = function(s) return function() return s end end },
    }
end
package.preload["socketutil"] = function()
    return {
        set_timeout = function() end,
        reset_timeout = function() end,
        table_sink = function(t)
            return function(chunk)
                if chunk then
                    t[#t + 1] = chunk
                end
                return 1
            end
        end,
    }
end

local Jwt = require("skoob_jwt")
local Sync = require("skoob_sync")
local Settings = require("skoob_settings")
local Api = require("skoob_api")

local function makeMemSettings()
    local data = {}
    local store = {
        readSetting = function(_self, k) return data[k] end,
        saveSetting = function(_self, k, v) data[k] = v end,
        flush = function() end,
    }
    return Settings:new(store)
end

local function assert_eq(actual, expected, label)
    if actual ~= expected then
        error(string.format("FAIL %s: expected %s, got %s", label, tostring(expected), tostring(actual)))
    end
end

local VALID_JWT = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJleHAiOjk5OTk5OTk5OTl9.sig"
local EXPIRING_JWT = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJleHAiOjEwMDB9.sig"
local NONE_JWT = "eyJhbGciOiJub25lIn0.eyJleHAiOjk5OTk5OTk5OTl9.sig"

assert_eq(Jwt.isValid(VALID_JWT), true, "valid jwt")
assert_eq(Jwt.isValid(NONE_JWT), false, "alg none rejected")
assert_eq(Jwt.needsRefresh(VALID_JWT, 1000000), false, "far exp does not refresh")
assert_eq(Jwt.needsRefresh(EXPIRING_JWT, 900), true, "inside 1h margin refreshes")

local t, v = Sync.computeProgress("pages", 0.5, 300)
assert_eq(t, "pages", "pages mode type")
assert_eq(v, 150, "pages mode value")

t, v = Sync.computeProgress("pages", 0.426, nil)
assert_eq(t, "percentage", "pages fallback type")
assert_eq(v, 43, "pages fallback value")

t, v = Sync.computeProgress("percentage", 1.2, 300)
assert_eq(t, "percentage", "percentage mode type")
assert_eq(v, 100, "percentage clamp max")

local settings = makeMemSettings()
settings:setLink("abc", { edition_id = 10, title = "Dom Casmurro", pages = 200 })
assert_eq(settings:shelfView(), "grid", "default shelf view is grid")
settings:setShelfView("list")
assert_eq(settings:shelfView(), "list", "shelf view persists list")
settings:setShelfView("invalid")
assert_eq(settings:shelfView(), "list", "invalid shelf view ignored")

local calls = {}
local fakeApi
fakeApi = {
    fail = true,
    status = nil,
    postHistory = function(_self, edition_id, ptype, pval, text, is_spoiler)
        calls[#calls + 1] = { "history", edition_id, ptype, pval, text, is_spoiler }
        if fakeApi.fail then
            return nil, fakeApi.status, "err"
        end
        return { ok = true }, 200, nil
    end,
    setBookStatus = function(_self, edition_id, st)
        calls[#calls + 1] = { "status", edition_id, st }
        if fakeApi.fail then
            return nil, fakeApi.status, "err"
        end
        return { ok = true }, 200, nil
    end,
}

local sync = Sync:new(fakeApi, settings, function() return 1000 end)

local r1 = sync:pushProgress("abc", 0.1, { offline = true })
assert_eq(r1.state, "queued", "offline progress queued")
local r2 = sync:pushProgress("abc", 0.25, { offline = true })
assert_eq(r2.state, "queued", "second offline progress queued")
assert_eq(#settings:outbox(), 1, "offline progress deduplicated")
assert_eq(settings:outbox()[1].progress_value, 50, "latest offline progress kept")

local r3 = sync:setStatus("abc", "reading", { offline = true })
assert_eq(r3.state, "queued", "offline status queued")
assert_eq(#settings:outbox(), 2, "status kept alongside progress")

fakeApi.fail = false
local flush = sync:flushOutbox()
assert_eq(flush.sent, 2, "flush sent both")
assert_eq(flush.remaining, 0, "flush cleared outbox")
assert_eq(settings:getLink("abc").last_progress_value, 50, "link progress recorded")
assert_eq(settings:getLink("abc").status, "reading", "link status recorded")

local r4 = sync:pushProgress("abc", 0.25)
assert_eq(r4.state, "unchanged", "unchanged progress skipped")

local api_settings = makeMemSettings()
api_settings:setTokens(EXPIRING_JWT, VALID_JWT, "42")
local refreshed = false
local api = Api:new(api_settings, function() error("should not clear auth") end, {
    now = function() return 950 end,
    http_request = function(req)
        if req.url:find("refresh%-jwt") then
            refreshed = true
            req.sink('{"token":"' .. VALID_JWT .. '","refresh_token":"ref","id":"42"}')
            return 1, 200
        end
        req.sink('{"ok":true}')
        return 1, 200
    end,
})

local data, code = api:getMe()
assert_eq(refreshed, true, "api auto-refreshed expiring jwt")
assert_eq(code, 200, "api getMe succeeded after refresh")
assert_eq(data.ok, true, "api getMe returned decoded json")

local comment_settings = makeMemSettings()
comment_settings:setLink("b1", { edition_id = 99, title = "Livro", pages = 100 })
local c_sync = Sync:new(fakeApi, comment_settings, function() return 1000 end)
c_sync:pushProgress("b1", 0.1, { offline = true })
c_sync:pushProgress("b1", 0.2, { offline = true, text = "Ótimo capítulo!" })
c_sync:pushProgress("b1", 0.3, { offline = true })
assert_eq(#comment_settings:outbox(), 2, "comment kept while older plain progress collapsed")
assert_eq(comment_settings:outbox()[1].text, "Ótimo capítulo!", "commented entry preserved")
assert_eq(comment_settings:outbox()[2].progress_value, 30, "latest plain progress kept")

fakeApi.fail = true
fakeApi.status = 400
local drop_res = c_sync:flushOutbox()
assert_eq(drop_res.dropped, 2, "permanent 400 dropped from outbox")
assert_eq(drop_res.remaining, 0, "outbox cleared after permanent 400")

local stop_settings = makeMemSettings()
stop_settings:setLink("b2", { edition_id = 100, title = "Livro 2", pages = 100 })
local s_sync = Sync:new(fakeApi, stop_settings, function() return 1000 end)
s_sync:pushProgress("b2", 0.5, { offline = true })
s_sync:setStatus("b2", "read", { offline = true })
fakeApi.status = 401
local stop_res = s_sync:flushOutbox()
assert_eq(stop_res.auth_failed, true, "flush stops on 401")
assert_eq(stop_res.remaining, 2, "flush preserves items on 401")

local retry_settings = makeMemSettings()
retry_settings:setTokens(VALID_JWT, VALID_JWT, "42")
local me_calls = 0
local ref_calls = 0
local api2 = Api:new(retry_settings, function() error("should not clear auth") end, {
    now = function() return 1000 end,
    http_request = function(req)
        if req.url:find("refresh%-jwt") then
            ref_calls = ref_calls + 1
            req.sink('{"token":"' .. VALID_JWT .. '","refresh_token":"ref","id":"42"}')
            return 1, 200
        end
        me_calls = me_calls + 1
        if me_calls == 1 then
            return 1, 401
        end
        req.sink('{"ok":true}')
        return 1, 200
    end,
})
local d2, c2 = api2:getMe()
assert_eq(ref_calls, 1, "401 triggers single refresh")
assert_eq(me_calls, 2, "401 retries request once")
assert_eq(c2, 200, "retry succeeds")
assert_eq(d2.ok, true, "retry returns body")

local auth_cleared = false
local fail_ref_settings = makeMemSettings()
fail_ref_settings:setTokens(VALID_JWT, VALID_JWT, "42")
local api3 = Api:new(fail_ref_settings, function() auth_cleared = true end, {
    now = function() return 1000 end,
    http_request = function(req)
        if req.url:find("refresh%-jwt") then
            return 1, 401
        end
        return 1, 401
    end,
})
local d3, c3 = api3:getMe()
assert_eq(d3, nil, "failed refresh returns nil")
assert_eq(c3, 401, "failed refresh returns 401")
assert_eq(auth_cleared, true, "failed refresh invokes onAuthFailed")

local bo_settings = makeMemSettings()
bo_settings:setTokens(VALID_JWT, VALID_JWT, "42")
local net_calls = 0
local api4 = Api:new(bo_settings, function() end, {
    now = function() return 5000 end,
    http_request = function()
        net_calls = net_calls + 1
        return nil, "timeout"
    end,
})
local _, _, e1 = api4:getMe()
assert_eq(e1, "timeout", "network timeout surfaced")
assert_eq(bo_settings:isUnreachable(5050), true, "backoff armed for 120s")
local _, _, e2 = api4:getMe()
assert_eq(e2, "unreachable", "backoff skips subsequent call")
assert_eq(net_calls, 1, "http not called during backoff")
api4:clearBackoff()
assert_eq(bo_settings:isUnreachable(5050), false, "clearBackoff resets unreachable")

local seen_urls = {}
local q_settings = makeMemSettings()
q_settings:setTokens(VALID_JWT, VALID_JWT, "42")
local api5 = Api:new(q_settings, function() end, {
    now = function() return 1000 end,
    http_request = function(req)
        seen_urls[#seen_urls + 1] = req.url
        req.sink('{"ok":true}')
        return 1, 200
    end,
})
api5:getBookshelf("reading", 1, 30)
assert_eq(seen_urls[1], "https://prd-api.skoob.com.br/api/v1/bookshelf?bookshelf_type=all&filter=reading&limit=30&page=1", "bookshelf sends bookshelf_type=all and filter=reading")
api5:getBookshelf("all", 2, 6, "all", "Orwell", "title")
assert_eq(seen_urls[2], "https://prd-api.skoob.com.br/api/v1/bookshelf?bookshelf_type=all&filter=all&limit=6&page=2&search_term=Orwell&search_type=title", "bookshelf sends search_term and search_type")
api5:getBookOptions(123)
assert_eq(seen_urls[3], "https://prd-api.skoob.com.br/api/v1/book/123/options", "getBookOptions endpoint")

local pt_settings = makeMemSettings()
pt_settings:setTokens(VALID_JWT, VALID_JWT, "42")
local api6 = Api:new(pt_settings, function() end, {
    now = function() return 1000 end,
    http_request = function(req)
        if req.url:find("bookshelf/add") then
            req.sink("Book added to your bookshelf successfully")
            return 1, 200
        elseif req.url:find("book/history") then
            req.sink("History saved")
            return 1, 200
        end
        return nil, "unexpected"
    end,
})
local ds, cs, es = api6:setBookStatus(11756282, "reading")
assert_eq(cs, 200, "setBookStatus plain text HTTP 200")
assert_eq(es, nil, "setBookStatus plain text no error")
assert_eq(ds.message, "Book added to your bookshelf successfully", "setBookStatus plain text message")

local dh, ch, eh = api6:postHistory(11756282, "percentage", 30)
assert_eq(ch, 200, "postHistory plain text HTTP 200")
assert_eq(eh, nil, "postHistory plain text no error")
assert_eq(dh.message, "History saved", "postHistory plain text message")

local registered_menu = nil
local registered_actions = {}
local shown_widgets = {}
local color_mode = false
local night_mode = false
local function makeBoxStub(name)
    local cls = {}
    cls.__index = cls
    function cls:new(o)
        o = o or {}
        o._kind = name
        o.getSize = o.getSize or function(s)
            if name == "VerticalGroup" or name == "HorizontalGroup" then
                s._cached_count = #s
            end
            return { w = 100, h = 40 }
        end
        setmetatable(o, self)
        if type(o.init) == "function" then
            o:init()
        end
        return o
    end
    function cls:extend(o)
        o = o or {}
        o.__index = o
        return setmetatable(o, self)
    end
    return cls
end

G_reader_settings = {
    isTrue = function(_self, k) return k == "night_mode" and night_mode end,
    readSetting = function(_self, k) return k == "language" and "pt_BR" or nil end,
}

package.preload["libs/libkoreader-lfs"] = function()
    return {
        attributes = function() return nil end,
        mkdir = function() return true end,
    }
end
package.preload["ffi/blitbuffer"] = function()
    return {
        COLOR_BLACK = "#000000",
        COLOR_WHITE = "#FFFFFF",
        COLOR_GRAY = "#888888",
        COLOR_DARK_GRAY = "#555555",
        COLOR_LIGHT_GRAY = "#DDDDDD",
        COLOR_GRAY_2 = "#222222",
        COLOR_GRAY_4 = "#444444",
        COLOR_GRAY_E = "#EEEEEE",
        colorFromString = function(s) return s end,
    }
end
local screen_w, screen_h = 1072, 1448
local hw_invert_mode = false
package.preload["device"] = function()
    return {
        screen = {
            getWidth = function() return screen_w end,
            getHeight = function() return screen_h end,
            scaleBySize = function(_self, v) return v end,
            isColorScreen = function() return color_mode end,
            canHWInvert = function() return hw_invert_mode end,
        },
        hasKeys = function() return false end,
        input = { group = { Back = "Back" } },
    }
end
package.preload["ui/size"] = function()
    return {
        padding = { large = 12, default = 8 },
        margin = { default = 6 },
        radius = { window = 10, button = 6 },
        border = { thin = 1, window = 2 },
    }
end
package.preload["ui/font"] = function()
    return { getFace = function(_self, name, size) return { name = name, size = size } end }
end
package.preload["ui/geometry"] = function()
    return {
        new = function(_self, o)
            o = o or {}
            o.intersectWith = function() return false end
            o.notIntersectWith = function() return true end
            return o
        end,
    }
end
package.preload["ui/gesturerange"] = function() return makeBoxStub("GestureRange") end
package.preload["ui/widget/buttontable"] = function() return makeBoxStub("ButtonTable") end
package.preload["ui/widget/container/centercontainer"] = function() return makeBoxStub("CenterContainer") end
package.preload["ui/widget/container/framecontainer"] = function() return makeBoxStub("FrameContainer") end
package.preload["ui/widget/container/inputcontainer"] = function() return makeBoxStub("InputContainer") end
package.preload["ui/widget/horizontalgroup"] = function() return makeBoxStub("HorizontalGroup") end
package.preload["ui/widget/horizontalspan"] = function() return makeBoxStub("HorizontalSpan") end
package.preload["ui/widget/imagewidget"] = function() return makeBoxStub("ImageWidget") end
package.preload["ui/widget/linewidget"] = function() return makeBoxStub("LineWidget") end
package.preload["ui/widget/progresswidget"] = function() return makeBoxStub("ProgressWidget") end
package.preload["ui/widget/textboxwidget"] = function() return makeBoxStub("TextBoxWidget") end
package.preload["ui/widget/textwidget"] = function() return makeBoxStub("TextWidget") end
package.preload["ui/widget/verticalgroup"] = function() return makeBoxStub("VerticalGroup") end
package.preload["ui/widget/verticalspan"] = function() return makeBoxStub("VerticalSpan") end
package.preload["ui/widget/buttondialog"] = function() return makeBoxStub("ButtonDialog") end
package.preload["ui/widget/confirmbox"] = function() return makeBoxStub("ConfirmBox") end
package.preload["ui/widget/infomessage"] = function() return makeBoxStub("InfoMessage") end
package.preload["ui/widget/inputdialog"] = function()
    local cls = makeBoxStub("InputDialog")
    cls.onShowKeyboard = function() end
    return cls
end
package.preload["ui/widget/menu"] = function() return makeBoxStub("Menu") end
package.preload["ui/widget/multiinputdialog"] = function() return makeBoxStub("MultiInputDialog") end
package.preload["ui/network/manager"] = function() return { isConnected = function() return true end } end
local closed_widgets = {}
local dirty_calls = {}
local scheduled_tasks = {}
local unscheduled_tasks = {}
package.preload["ui/uimanager"] = function()
    return {
        show = function(_self, w) shown_widgets[#shown_widgets + 1] = w end,
        close = function(_self, w) closed_widgets[#closed_widgets + 1] = w end,
        scheduleIn = function(_self, _delay, fn) scheduled_tasks[#scheduled_tasks + 1] = fn end,
        unschedule = function(_self, fn) unscheduled_tasks[#unscheduled_tasks + 1] = fn end,
        setDirty = function(_self, w, mode, region) dirty_calls[#dirty_calls + 1] = { widget = w, mode = mode, region = region } end,
        forceRePaint = function() end,
    }
end
package.preload["dispatcher"] = function() return { registerAction = function(_, name, def) registered_actions[name] = def end } end
package.preload["gettext"] = function() return function(s) return s end end
package.preload["ffi/util"] = function() return { template = function(s, ...) return s end } end
package.preload["ui/rendertext"] = function()
    local function charCount(s)
        local n = 0
        for _ in tostring(s or ""):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
            n = n + 1
        end
        return n
    end
    return {
        sizeUtf8Text = function(_self, _x, max_w, face, text)
            local cw = math.floor((face and face.size or 16) * 0.55)
            local w = charCount(text) * cw
            if max_w and max_w > 0 and w > max_w then
                w = max_w
            end
            return { x = w, y = face and face.size or 16 }
        end,
        renderUtf8Text = function(_self, bb, x, y, face, text, _kerning, _bold, fgcolor)
            if bb and bb._ops then
                bb._ops[#bb._ops + 1] = { op = "text", x = x, y = y, text = text, color = fgcolor, face = face }
            end
            local cw = math.floor((face and face.size or 16) * 0.55)
            return charCount(text) * cw
        end,
    }
end
package.preload["ui/widget/container/widgetcontainer"] = function() return makeBoxStub("WidgetContainer") end

local I18n = require("skoob_i18n")
I18n.setLanguage("pt_BR")
assert_eq(I18n._("Bookshelf"), "Estante", "pt_BR translation loaded")
assert_eq(I18n.T(I18n._("%1 / %2"), "2", "5"), "2 / 5", "template substitutes placeholders")
I18n.setLanguage("en_US")
assert_eq(I18n._("Bookshelf"), "Bookshelf", "en_US uses English source string")
I18n.setLanguage("pt_BR")

local Theme = require("skoob_theme")
color_mode = false
night_mode = false
assert_eq(Theme.palette().is_color, false, "theme defaults to e-ink grayscale")
assert_eq(Theme.palette().is_night, false, "day mode default")
assert_eq(Theme.palette().accent, "#000000", "e-ink accent is black")

night_mode = true
-- E-ink monochrome relies on KOReader HW/SW framebuffer inversion (avoid double inversion).
assert_eq(Theme.palette().is_night, false, "e-ink night mode delegates inversion to KOReader")
assert_eq(Theme.palette().surface, "#FFFFFF", "e-ink night surface stays white before framebuffer invert")
assert_eq(Theme.palette().accent, "#000000", "e-ink night accent stays black before framebuffer invert")

color_mode = true
night_mode = false
assert_eq(Theme.palette().is_color, true, "theme adapts to color screen")
assert_eq(Theme.palette().accent, "#1D9BF0", "color accent is skoob blue")
assert_eq(Theme.statusStyle("read").border, "#19A962", "color status style read is green")

night_mode = true
assert_eq(Theme.palette().surface, "#15202B", "color night surface is dim slate")
assert_eq(Theme.palette().bg, "#15202B", "color night bg is dim slate")
color_mode = false
night_mode = false

local ep = Theme.palette()
assert_eq(ep.bg, "#FFFFFF", "e-ink day bg is pure white")
assert_eq(ep.ink, "#000000", "e-ink day ink is pure black")
assert_eq(ep.button_bg, "#000000", "e-ink day button_bg is black")
assert_eq(ep.button_text, "#FFFFFF", "e-ink day button_text is white")

night_mode = true
local enp = Theme.palette()
assert_eq(enp.bg, "#FFFFFF", "e-ink night bg stays white before framebuffer invert")
assert_eq(enp.ink, "#000000", "e-ink night ink stays black before framebuffer invert")
assert_eq(enp.button_bg, "#000000", "e-ink night button_bg stays black before framebuffer invert")
assert_eq(enp.button_text, "#FFFFFF", "e-ink night button_text stays white before framebuffer invert")
night_mode = false

color_mode = true
package.loaded["common/ui/accent"] = {
    isEnabled = function() return true end,
    color = function() return "#FF5500" end,
    foreground = function() return "#FFFFFF" end,
}
local zap = Theme.palette()
assert_eq(zap.button_bg, "#FF5500", "zenos accent overrides button_bg")
assert_eq(zap.button_text, "#FFFFFF", "zenos accent overrides button_text")

package.loaded["common/ui/accent"] = {
    isEnabled = function() error("boom") end,
    color = function() error("boom") end,
}
local zfb = Theme.palette()
assert_eq(zfb.button_bg, "#1D9BF0", "broken zenos accent falls back cleanly")
package.loaded["common/ui/accent"] = nil
color_mode = false

local tm = Theme.metrics()
assert_eq(tm.titlebar_h > 0, true, "metrics titlebar_h positive")
assert_eq(tm.toolbar_h > 0, true, "metrics toolbar_h positive")
assert_eq(tm.nav_h > 0, true, "metrics nav_h positive")
assert_eq(tm.touch_min > 0, true, "metrics touch_min positive")
for _i, role in ipairs({ "title", "heading", "body", "small", "tiny", "nav" }) do
    assert_eq(type(Theme.face(role)), "table", "Theme.face returns face for " .. role)
end

local expected_svgs = {
    "shelf", "search", "profile", "queue", "grid", "list", "sort", "sync",
    "comment", "status", "star", "back", "close", "more", "settings",
    "check", "clock", "detail", "link", "chevron_down",
}
for _i, name in ipairs(expected_svgs) do
    local f = io.open("skoob.koplugin/icons/" .. name .. ".svg", "r")
    assert_eq(f ~= nil, true, "svg icon exists: " .. name)
    local svg_body = f:read("*a")
    f:close()
    assert_eq(svg_body:find("<svg") ~= nil, true, "svg icon valid tag: " .. name)
end

local Covers = require("skoob_covers")
assert_eq(Covers.isAllowedUrl("https://skoob.s3.amazonaws.com/a.jpg"), true, "https cover allowed")
assert_eq(Covers.isAllowedUrl("file:///etc/passwd"), false, "non-http cover rejected")
assert_eq(Covers.sanitizeId("11756282/../x"), "11756282x", "sanitizeId strips path traversal")
local covers = Covers:new("/tmp/test_skoob_covers")
assert_eq(covers:avatarPath("42/../x"), "/tmp/test_skoob_covers/avatar_42x.jpg", "avatarPath sanitizes id")

local sample_books = {
    { edition_id = 1, title = "1984", author = "George Orwell", status = "reading", pages = 336 },
    { edition_id = 2, title = "Duna", author = "Frank Herbert", status = "want_to_read", pages = 680 },
}

local function makeFakeBB(opts)
    opts = opts or {}
    local bb = {
        _ops = {},
        paintRect = function(self, x, y, w, h, c)
            self._ops[#self._ops + 1] = { op = "rect", x = x, y = y, w = w, h = h, color = c }
        end,
        paintRectRGB32 = function(self, x, y, w, h, c)
            self._ops[#self._ops + 1] = { op = "rect", x = x, y = y, w = w, h = h, color = c }
        end,
        paintRoundedRect = function(self, x, y, w, h, c, r)
            if opts.fail_rounded then
                error("paintRoundedRect unsupported")
            end
            self._ops[#self._ops + 1] = { op = "rrect", x = x, y = y, w = w, h = h, color = c, r = r }
        end,
        paintRoundedRectRGB32 = function(self, x, y, w, h, c, r)
            if opts.fail_rounded then
                error("paintRoundedRectRGB32 unsupported")
            end
            self._ops[#self._ops + 1] = { op = "rrect", x = x, y = y, w = w, h = h, color = c, r = r }
        end,
        paintBorder = function(self, x, y, w, h, s, c, r)
            self._ops[#self._ops + 1] = { op = "border", x = x, y = y, w = w, h = h, s = s, color = c, r = r }
        end,
        paintBorderRGB32 = function(self, x, y, w, h, s, c, r)
            self._ops[#self._ops + 1] = { op = "border", x = x, y = y, w = w, h = h, s = s, color = c, r = r }
        end,
    }
    return bb
end

local Dialogs = require("skoob_dialogs")
assert_eq(type(Dialogs.withLoading), "function", "Dialogs.withLoading exported")
local prev_w, prev_h = screen_w, screen_h
screen_w, screen_h = 600, 800

local picked_status = nil
local canceled_status = false
local status_dlg = Dialogs.StatusPicker:new({
    book_title = "1984",
    current_status = "reading",
    statuses = { { key = "reading", label = "Lendo" }, { key = "read", label = "Lido" } },
    on_select = function(item) picked_status = item.key end,
    on_cancel = function() canceled_status = true end,
})
status_dlg:paintTo(makeFakeBB(), 0, 0)
assert_eq(#status_dlg.hitboxes, 3, "status picker has close + 2 status rows")
status_dlg:onTapSheet(nil, { pos = { x = status_dlg.hitboxes[3].x + 5, y = status_dlg.hitboxes[3].y + 5 } })
assert_eq(picked_status, "read", "status picker tap triggers on_select")
status_dlg:onTapSheet(nil, { pos = { x = 2, y = 2 } })
assert_eq(canceled_status, true, "status picker outside tap triggers on_cancel")

local picked_rating = nil
local rating_dlg = Dialogs.RatingPicker:new({
    book_title = "1984",
    current_rating = 4,
    on_select = function(stars) picked_rating = stars end,
})
rating_dlg:paintTo(makeFakeBB(), 0, 0)
assert_eq(#rating_dlg.hitboxes, 7, "rating picker has close + 5 stars + later")
local star5 = nil
for _i, hb in ipairs(rating_dlg.hitboxes) do
    if hb.id == "rate:5" then star5 = hb end
end
assert_eq(star5 ~= nil, true, "rating picker exposes rate:5 hitbox")
rating_dlg:onTapSheet(nil, { pos = { x = star5.x + 2, y = star5.y + 2 } })
assert_eq(picked_rating, 5, "rating picker tap returns 5 stars")

local ctx_action = nil
local ctx_dlg = Dialogs.BookContextSheet:new({
    book = sample_books[1],
    status_label = "Lendo",
    actions = {
        { id = "details", label = "Detalhes", icon = "detail", callback = function() ctx_action = "details" end },
        { id = "status", label = "Status", icon = "status", callback = function() ctx_action = "status" end },
    },
})
ctx_dlg:paintTo(makeFakeBB(), 0, 0)
assert_eq(#ctx_dlg.hitboxes >= 3, true, "context sheet has close + action rows")
ctx_dlg:onTapSheet(nil, { pos = { x = ctx_dlg.hitboxes[2].x + 5, y = ctx_dlg.hitboxes[2].y + 5 } })
assert_eq(ctx_action, "details", "context sheet action callback runs")

local picked_filter = nil
local filter_dlg = Dialogs.ShelfFilterSheet:new({
    filters = { { key = "reading", label = "Lendo" }, { key = "all", label = "Todos" } },
    active_filter = "reading",
    on_select = function(k) picked_filter = k end,
})
filter_dlg:paintTo(makeFakeBB(), 0, 0)
assert_eq(#filter_dlg.hitboxes, 3, "filter sheet has close + 2 filters")
filter_dlg:onTapSheet(nil, { pos = { x = filter_dlg.hitboxes[3].x + 5, y = filter_dlg.hitboxes[3].y + 5 } })
assert_eq(picked_filter, "all", "filter sheet triggers on_select")

local picked_sort = nil
local sort_dlg = Dialogs.SortSheet:new({
    options = { { key = "title", label = "Título" }, { key = "rating", label = "Nota" } },
    active_sort = "title",
    on_select = function(k) picked_sort = k end,
})
sort_dlg:paintTo(makeFakeBB(), 0, 0)
assert_eq(#sort_dlg.hitboxes, 3, "sort sheet has close + 2 options")
sort_dlg:onTapSheet(nil, { pos = { x = sort_dlg.hitboxes[3].x + 5, y = sort_dlg.hitboxes[3].y + 5 } })
assert_eq(picked_sort, "rating", "sort sheet triggers on_select")

local act_fired = nil
local actions_dlg = Dialogs.ActionsSheet:new({
    title = "Skoob",
    actions = { { id = "settings", label = "Configurações", icon = "settings", callback = function() act_fired = "settings" end } },
})
actions_dlg:paintTo(makeFakeBB(), 0, 0)
assert_eq(#actions_dlg.hitboxes, 2, "actions sheet has close + 1 action")
actions_dlg:onTapSheet(nil, { pos = { x = actions_dlg.hitboxes[2].x + 5, y = actions_dlg.hitboxes[2].y + 5 } })
assert_eq(act_fired, "settings", "actions sheet triggers callback")

screen_w, screen_h = prev_w, prev_h

local smart_day = "2026-12-21"
local smart_log = {}
local smart_put_fail = false
local smart_api = {
    postHistory = function(_self, ed, ptype, pval, text)
        smart_log[#smart_log + 1] = { "POST", ed, ptype, pval, text }
        return { message = "History saved" }, 200, nil
    end,
    getBookHistory = function()
        return { items = { { id = "h123" } } }, 200, nil
    end,
    updateHistory = function(_self, hid, ed, ptype, pval)
        smart_log[#smart_log + 1] = { "PUT", hid, ed, ptype, pval }
        if smart_put_fail then
            return nil, 404, "not found"
        end
        return { message = "History updated" }, 200, nil
    end,
    setBookRating = function(_self, ed, r)
        smart_log[#smart_log + 1] = { "RATING", ed, r }
        return { message = "ok" }, 200, nil
    end,
}
local smart_settings = makeMemSettings()
smart_settings:setLink("s1", { edition_id = 11756282, title = "1984", pages = 336 })
local smart_sync = Sync:new(smart_api, smart_settings, function() return 1000 end, function() return smart_day end)

local sr1 = smart_sync:pushProgress("s1", 0.30, { force = true })
assert_eq(sr1.state, "sent", "first smart sync sent")
assert_eq(sr1.updated, false, "first smart sync uses POST")
assert_eq(smart_log[1][1], "POST", "first smart call is POST")
assert_eq(smart_settings:getLink("s1").history_entry.id, "h123", "history id saved for today")

local sr2 = smart_sync:pushProgress("s1", 0.35, { force = true })
assert_eq(sr2.updated, true, "same-day plain sync uses PUT")
assert_eq(smart_log[2][1], "PUT", "second smart call is PUT")
assert_eq(smart_log[2][2], "h123", "PUT targets saved history id")

local sr3 = smart_sync:pushProgress("s1", 0.40, { text = "Capítulo incrível!" })
assert_eq(sr3.updated, false, "comment sync always uses POST")
assert_eq(smart_log[3][1], "POST", "comment call is POST")
assert_eq(smart_settings:getLink("s1").history_entry.id, "h123", "comment keeps plain history id")

smart_put_fail = true
local sr4 = smart_sync:pushProgress("s1", 0.45, { force = true })
assert_eq(sr4.updated, false, "PUT 404 falls back to POST")
assert_eq(smart_log[4][1], "PUT", "attempted PUT first")
assert_eq(smart_log[5][1], "POST", "fell back to POST")
smart_put_fail = false

smart_day = "2026-12-22"
local sr5 = smart_sync:pushProgress("s1", 0.50, { force = true })
assert_eq(sr5.updated, false, "next day creates new POST entry")
assert_eq(smart_log[6][1], "POST", "next day call is POST")

local rr = smart_sync:setRating("s1", 5)
assert_eq(rr.state, "sent", "rating sent")
assert_eq(smart_settings:getLink("s1").rating, 5, "rating stored on link")

local api_extra_urls = {}
local ex_settings = makeMemSettings()
ex_settings:setTokens(VALID_JWT, VALID_JWT, "42")
local api_ex = Api:new(ex_settings, function() end, {
    now = function() return 1000 end,
    http_request = function(req)
        api_extra_urls[#api_extra_urls + 1] = req.method .. " " .. req.url
        if req.url:find("history/h1") or req.url:find("rating") then
            req.sink("Updated")
        else
            req.sink('{"ok":true}')
        end
        return 1, 200
    end,
})
api_ex:updateHistory("h1", 11756282, "pages", 120)
api_ex:getStatistics(2026)
api_ex:getReadingGoal(2026)
api_ex:setBookRating(11756282, 4)
assert_eq(api_extra_urls[1], "PUT https://prd-api.skoob.com.br/api/v1/book/history/h1", "updateHistory URL")
assert_eq(api_extra_urls[2], "GET https://prd-api.skoob.com.br/api/v1/user/statistics?year=2026", "getStatistics URL")
assert_eq(api_extra_urls[3], "GET https://prd-api.skoob.com.br/api/v1/bookshelf?bookshelf_type=all&filter=reading_goal&limit=1&page=1&year=2026", "getReadingGoal URL")
assert_eq(api_extra_urls[4], "PUT https://prd-api.skoob.com.br/api/v1/book/11756282/rating", "setBookRating URL")

local meta = dofile("skoob.koplugin/_meta.lua")
assert_eq(meta.name, nil, "_meta omits deprecated name field")
assert_eq(meta.version, "3.0.0", "_meta version")

local Skoob = require("main")
local ui_store_data = {}
local orig_open = require("luasettings").open
package.loaded["luasettings"].open = function()
    return {
        readSetting = function(_, k) return ui_store_data[k] end,
        saveSetting = function(_, k, v) ui_store_data[k] = v end,
        flush = function() end,
    }
end
local plugin = Skoob:new({
    ui = {
        menu = { registerToMainMenu = function(_, p) registered_menu = p end },
        doc_settings = { readSetting = function(_, k) return k == "partial_md5_checksum" and "md5abc" or nil end },
        document = {},
        rolling = { getLastPercent = function() return 0.5 end },
    },
})
package.loaded["luasettings"].open = orig_open

assert_eq(registered_menu, plugin, "main registers menu")
assert_eq(registered_actions["skoob_open_panel"] ~= nil, true, "dispatcher open_panel registered")
assert_eq(registered_actions["skoob_open_shelf"] ~= nil, true, "dispatcher open_shelf registered")
assert_eq(registered_actions["skoob_open_profile"] ~= nil, true, "dispatcher open_profile registered")
assert_eq(registered_actions["skoob_sync_now"] ~= nil, true, "dispatcher sync_now registered")
assert_eq(registered_actions["skoob_link_book"] ~= nil, true, "dispatcher link_book registered")
assert_eq(registered_actions["skoob_set_status"] ~= nil, true, "dispatcher set_status registered")
shown_widgets = {}
plugin:onReaderReady()
assert_eq(plugin.digest, "md5abc", "onReaderReady reads partial_md5_checksum")
plugin:showPanel()
assert_eq(#shown_widgets, 1, "showPanel inside reader displays SkoobPopup")
assert_eq(type(shown_widgets[1].onTapPopup), "function", "showPanel inside reader opens SkoobPopup")

plugin.digest = nil
plugin.ui.document = nil
shown_widgets = {}
plugin:showPanel()
assert_eq(#shown_widgets, 1, "showPanel outside reader displays SkoobHub")
assert_eq(type(shown_widgets[1].onTapHub), "function", "showPanel outside reader opens SkoobHub")
assert_eq(shown_widgets[1].active_tab, "shelf", "showPanel outside reader defaults to shelf tab")

local orig_online = package.loaded["ui/network/manager"].isConnected
package.loaded["ui/network/manager"].isConnected = function() return false end
plugin.settings:setTokens(VALID_JWT, VALID_JWT, "42")
plugin.active_hub = nil
shown_widgets = {}
plugin:showBookshelf("reading", 1, nil)
assert_eq(#shown_widgets >= 1 and type(plugin.active_hub) == "table", true, "offline showBookshelf still opens Hub")
assert_eq(plugin.active_hub.shelf.offline, true, "offline showBookshelf marks shelf offline")

shown_widgets = {}
plugin:showProfile(false)
assert_eq(plugin.active_hub.active_tab, "profile", "offline showProfile switches Hub to profile tab")

shown_widgets = {}
plugin:showSearchDialog()
assert_eq(#shown_widgets >= 1, true, "showSearchDialog works even with digest == nil")
package.loaded["ui/network/manager"].isConnected = orig_online

local old_hub = plugin:openHub({ tab = "shelf" })
local new_hub = plugin:openHub({ tab = "profile" })
old_hub:onCloseWidget()
assert_eq(plugin.active_hub, new_hub, "stale Hub onCloseWidget does not clear active_hub")

plugin.ui.document = {}
plugin.digest = "md5abc"
plugin.settings:setTokens(VALID_JWT, VALID_JWT, "42")
plugin:handleAuthExpired()
assert_eq(plugin.settings:accessToken(), nil, "handleAuthExpired clears access_token")
assert_eq(plugin.settings:refreshToken(), nil, "handleAuthExpired clears refresh_token")
plugin:onCloseDocument()
assert_eq(plugin.digest, nil, "onCloseDocument clears digest")

local pt_catalog = dofile("skoob.koplugin/l10n/pt_BR.lua")
local lua_files = {
    "main.lua", "_meta.lua", "skoob_theme.lua", "skoob_canvas.lua",
    "skoob_scroll.lua", "skoob_dialogs.lua", "skoob_popup.lua",
    "skoob_hub_pages.lua", "skoob_hub.lua", "skoob_stats.lua",
}
local missing_i18n = {}
for _i, fname in ipairs(lua_files) do
    local f = io.open("skoob.koplugin/" .. fname, "r")
    if f then
        local src = f:read("*a")
        f:close()
        for key in src:gmatch('_%("([^"]+)"%)') do
            if pt_catalog[key] == nil then
                missing_i18n[#missing_i18n + 1] = fname .. ": " .. key
            end
        end
        for key in src:gmatch("_%(%'([^']+)%'%)") do
            if pt_catalog[key] == nil then
                missing_i18n[#missing_i18n + 1] = fname .. ": " .. key
            end
        end
    end
end
assert_eq(#missing_i18n, 0, "all pt_BR keys translated (missing: " .. table.concat(missing_i18n, "; ") .. ")")

local menu_items = {}
plugin:addToMainMenu(menu_items)
assert_eq(type(menu_items.skoob), "table", "menu item added")
assert_eq(type(menu_items.skoob.sub_item_table_func), "function", "menu item keeps submenu func for ZenOS compatibility")
local sub_items = menu_items.skoob.sub_item_table_func()
assert_eq(type(sub_items), "table", "sub_item_table_func returns a table (prevents ZenOS plugin_scan.lua:320 crash)")
assert_eq(#sub_items > 0, true, "sub_item_table_func returns non-empty menu items")
assert_eq(type(plugin.open), "function", "plugin exposes open() for ZenOS 1-tap launcher re-scan")
do
    local orig_show_panel = plugin.showPanel
    local opened = false
    plugin.showPanel = function() opened = true end
    plugin:open()
    plugin.showPanel = orig_show_panel
    assert_eq(opened, true, "plugin:open() delegates to showPanel()")
end

local Canvas = require("skoob_canvas")
local Scroll = require("skoob_scroll")

local truncated_utf8 = ("Ação"):sub(1, 2)
assert_eq(Canvas.fixUtf8(truncated_utf8, ""), "A", "fixUtf8 strips incomplete UTF-8 lead byte")
assert_eq(Canvas.fixUtf8("Café com leite", ""), "Café com leite", "fixUtf8 keeps valid UTF-8")
local ell = Canvas.ellipsize("Ação extraordinária de leitura", 90, Theme.face("body"))
assert_eq(ell:sub(-3), "…", "ellipsize appends UTF-8 ellipsis")
assert_eq(Canvas.fixUtf8(ell, "ERR"), ell, "ellipsize produces valid UTF-8")
local wrapped = Canvas.wrapLines("Primeira palavra segunda terceira quarta quinta sexta", 140, Theme.face("body"), 2)
assert_eq(#wrapped, 2, "wrapLines respects max_lines")

local fail_bb = makeFakeBB({ fail_rounded = true })
Canvas.roundedRect(fail_bb, 10, 10, 100, 40, "#000000", 8)
assert_eq(fail_bb._ops[1].op, "rect", "roundedRect falls back to rect when unsupported")

local orig_img_new = package.loaded["ui/widget/imagewidget"].new
package.loaded["ui/widget/imagewidget"].new = function() error("bad image") end
Canvas.clearCache()
local err_bb = makeFakeBB()
assert_eq(Canvas.icon(err_bb, "shelf", 0, 0, 24, { pal = Theme.palette() }), false, "icon returns false on ImageWidget error")
Canvas.cover(err_bb, "/tmp/bad.jpg", nil, "Duna", 0, 0, 80, 120, Theme.palette())
assert_eq(#err_bb._ops > 0, true, "cover draws placeholder fallback on error")
package.loaded["ui/widget/imagewidget"].new = orig_img_new

Canvas.clearCache()
local cache_bb = makeFakeBB()
for i = 1, 26 do
    Canvas.cover(cache_bb, "/tmp/c" .. i .. ".jpg", nil, "Book " .. i, 0, 0, 80, 120, Theme.palette())
end
assert_eq(Canvas.coverCacheCount() <= 24, true, "cover cache caps at 24 entries")

local hv = {}
Canvas.clearHits(hv)
Canvas.hit(hv, 0, 0, 100, 100, function() return "bg" end, "bg")
Canvas.hit(hv, 10, 10, 40, 40, function() return "fg" end, "fg", { on_hold = function() return "hold_fg" end })
assert_eq(Canvas.findHit(hv, 20, 20, false).id, "fg", "findHit gives priority to topmost hit")
assert_eq(Canvas.findHit(hv, 80, 80, false).id, "bg", "findHit finds background hit")
assert_eq(Canvas.findHit(hv, 80, 80, true), nil, "findHit ignores non-hold hit when is_hold")
assert_eq(Canvas.findHit(hv, 20, 20, true).id, "fg", "findHit matches hold hit")

local sc0 = Scroll.compute(200, 500, 100)
assert_eq(sc0.max_scroll, 0, "Scroll.compute returns 0 when content fits")
local sv = {}
Scroll.setBounds(sv, 0, 0, 600, 400, 100)
Scroll.drawScrollbar(sv, makeFakeBB(), 0, 0, Theme.palette())
assert_eq(sv.scrollbar, nil, "drawScrollbar clears state when max_scroll == 0")
local changed0 = Scroll.applyY(sv, 200, 0)
assert_eq(changed0, false, "applyY returns false when no scrollbar")

local drawn_list = {}
local items10 = {}
for i = 1, 10 do items10[i] = { id = i } end
local max_s = Scroll.list(sv, makeFakeBB(), items10, 0, 0, 600, 300, 0, 90, 10, function(item)
    drawn_list[#drawn_list + 1] = item.id
end)
assert_eq(max_s > 0, true, "Scroll.list returns positive max_scroll")
assert_eq(#drawn_list < 10, true, "Scroll.list culls off-screen items")

local drawn_grid = {}
local max_g = Scroll.grid(sv, makeFakeBB(), items10, 0, 0, 600, 220, 0, 3, 200, 10, function(item)
    drawn_grid[#drawn_grid + 1] = item.id
end)
assert_eq(max_g > 0, true, "Scroll.grid returns positive max_scroll")
assert_eq(#drawn_grid <= 6, true, "Scroll.grid culls rows outside viewport")

Scroll.setBounds(sv, 0, 0, 600, 300, 100)
Scroll.drawScrollbar(sv, makeFakeBB(), max_s, 0, Theme.palette())
assert_eq(sv.scrollbar ~= nil, true, "drawScrollbar records geometry")
local ch_mid, mid_val = Scroll.applyY(sv, 200, 0)
assert_eq(ch_mid, true, "applyY moves scroll at midpoint")
assert_eq(mid_val > 0 and mid_val <= max_s, true, "applyY clamps inside [0, max_scroll]")
local _, end_val = Scroll.applyY(sv, 9999, 0)
assert_eq(end_val, max_s, "applyY clamps bottom to max_scroll")
local drag_rects = Scroll.paintDragThumb(sv, makeFakeBB(), 300, Theme.palette())
assert_eq(type(drag_rects) == "table" and #drag_rects == 2, true, "paintDragThumb returns old and new small rects")
assert_eq(drag_rects[1].h <= sv.scrollbar.thumb_h + 2, true, "drag rect height stays thumb-sized")
assert_eq(drag_rects[2].h <= sv.scrollbar.thumb_h + 2, true, "old drag rect height stays thumb-sized")

local SkoobPopup = require("skoob_popup")
local p_prev_w, p_prev_h = screen_w, screen_h
screen_w, screen_h = 600, 800

local function hitById(view, id)
    for _i, hb in ipairs(view.hitboxes or {}) do
        if hb.id == id then
            return hb
        end
    end
    return nil
end

local popup_ev = {}
local disc_popup = SkoobPopup:new({
    connected = false,
    on_login = function() popup_ev[#popup_ev + 1] = "login" end,
    on_open_hub = function() popup_ev[#popup_ev + 1] = "hub" end,
})
disc_popup:paintTo(makeFakeBB(), 0, 0)
assert_eq(hitById(disc_popup, "login") ~= nil, true, "disconnected popup has login hit")
assert_eq(hitById(disc_popup, "open_hub") ~= nil, true, "disconnected popup has open_hub hit")
hitById(disc_popup, "login").callback()
hitById(disc_popup, "open_hub").callback()
assert_eq(popup_ev[1], "login", "disconnected popup fires login")
assert_eq(popup_ev[2], "hub", "disconnected popup fires open_hub")

local unlink_ev = {}
local unlink_popup = SkoobPopup:new({
    connected = true,
    user_label = "@reader",
    doc_title = "Neuromancer",
    doc_author = "William Gibson",
    on_link = function() unlink_ev[#unlink_ev + 1] = "link" end,
    on_open_hub = function() unlink_ev[#unlink_ev + 1] = "hub" end,
})
unlink_popup:paintTo(makeFakeBB(), 0, 0)
assert_eq(hitById(unlink_popup, "link") ~= nil, true, "unlinked popup has link hit")
assert_eq(hitById(unlink_popup, "open_hub") ~= nil, true, "unlinked popup has open_hub hit")
hitById(unlink_popup, "link").callback()
assert_eq(unlink_ev[1], "link", "unlinked popup fires link")

local link_ev = {}
local closed_outside = false
local link_popup = SkoobPopup:new({
    connected = true,
    user_label = "@reader",
    link = { edition_id = 1, title = "1984", author = "George Orwell", status = "reading", rating = 4, pages = 336 },
    status_label = "Lendo",
    percent = 0.42,
    progress_summary = "42% • p. 141 / 336",
    pending_count = 1,
    on_sync = function() link_ev[#link_ev + 1] = "sync" end,
    on_comment = function() link_ev[#link_ev + 1] = "comment" end,
    on_status = function() link_ev[#link_ev + 1] = "status" end,
    on_rate = function() link_ev[#link_ev + 1] = "rate" end,
    on_details = function() link_ev[#link_ev + 1] = "details" end,
    on_open_hub = function() link_ev[#link_ev + 1] = "hub" end,
    on_close = function() closed_outside = true end,
})
link_popup:paintTo(makeFakeBB(), 0, 0)
for _i, id in ipairs({ "close", "sync", "comment", "status", "rate", "details", "open_hub", "cover" }) do
    assert_eq(hitById(link_popup, id) ~= nil, true, "linked popup exposes hit: " .. id)
end
for _i, id in ipairs({ "sync", "comment", "status", "rate", "details", "open_hub" }) do
    hitById(link_popup, id).callback()
end
assert_eq(table.concat(link_ev, ","), "sync,comment,status,rate,details,hub", "linked popup fires all callbacks")
link_popup:onTapPopup(nil, { pos = { x = 1, y = 1 } })
assert_eq(closed_outside, true, "linked popup closes when tapped outside")

screen_w, screen_h = p_prev_w, p_prev_h

local SkoobHub = require("skoob_hub")
do
local h_prev_w, h_prev_h = screen_w, screen_h
screen_w, screen_h = 600, 800

local disc_hub = SkoobHub:new({ connected = false })
disc_hub:paintTo(makeFakeBB(), 0, 0)
assert_eq(hitById(disc_hub, "login") ~= nil, true, "hub disconnected has login hit")
assert_eq(hitById(disc_hub, "open_settings") ~= nil, true, "hub disconnected has settings hit")

local load_more_calls = 0
local held_book = nil
local many_books = {}
for i = 1, 12 do
    many_books[i] = {
        edition_id = i,
        title = "Livro " .. i,
        author = "Autor " .. i,
        status = (i % 3 == 0) and "read" or ((i % 2 == 0) and "want_to_read" or "reading"),
        pages = 200 + i * 10,
        rating = (i % 5) + 1,
    }
end
local shelf_hub = SkoobHub:new({
    connected = true,
    user_label = "@reader",
    active_tab = "shelf",
    pending_count = 2,
    shelf = {
        filter = "reading",
        sort = "default",
        view_mode = "grid",
        items = many_books,
        page = 1,
        total_pages = 3,
        loading_more = false,
    },
    get_progress_fn = function(b) return b.edition_id == 1 and 0.42 or nil end,
    status_label_fn = function(k) return k end,
    on_shelf_load_more = function() load_more_calls = load_more_calls + 1 end,
    on_shelf_book_hold = function(b) held_book = b end,
})
shelf_hub:paintTo(makeFakeBB(), 0, 0)
assert_eq(hitById(shelf_hub, "tab:shelf") ~= nil, true, "hub navbar shelf tab")
assert_eq(hitById(shelf_hub, "tab:search") ~= nil, true, "hub navbar search tab")
assert_eq(hitById(shelf_hub, "tab:profile") ~= nil, true, "hub navbar profile tab")
assert_eq(hitById(shelf_hub, "tab:queue") ~= nil, true, "hub navbar queue tab")
assert_eq(hitById(shelf_hub, "book:1") ~= nil, true, "hub grid renders book:1")
assert_eq(hitById(shelf_hub, "toolbar:filter") ~= nil, true, "hub shelf has filter pill")
assert_eq(hitById(shelf_hub, "toolbar:sort") ~= nil, true, "hub shelf has sort pill")
assert_eq(hitById(shelf_hub, "toolbar:view") ~= nil, true, "hub shelf has view toggle")
assert_eq(hitById(shelf_hub, "toolbar:search") ~= nil, true, "hub shelf has search pill")
hitById(shelf_hub, "book:1").on_hold()
assert_eq(held_book and held_book.edition_id, 1, "hub shelf hold fires on_shelf_book_hold")

shelf_hub:scrollToEnd()
shelf_hub:paintTo(makeFakeBB(), 0, 0)
assert_eq(load_more_calls, 0, "paintTo does not invoke on_shelf_load_more directly")
assert_eq(hitById(shelf_hub, "shelf:load_more") ~= nil, true, "shelf shows Load more pill at bottom")
hitById(shelf_hub, "shelf:load_more").callback()
assert_eq(load_more_calls, 1, "tapping Load more triggers on_shelf_load_more")
shelf_hub.shelf.loading_more = true
shelf_hub:paintTo(makeFakeBB(), 0, 0)
assert_eq(load_more_calls, 1, "loading_more blocks duplicate on_shelf_load_more")

shelf_hub:update({ shelf = { view_mode = "list", loading_more = false } })
shelf_hub:paintTo(makeFakeBB(), 0, 0)
assert_eq(hitById(shelf_hub, "book:1") ~= nil, true, "hub list view renders book:1")

local offline_hub = SkoobHub:new({
    connected = true,
    active_tab = "shelf",
    shelf = { filter = "reading", items = {}, offline = true },
})
offline_hub:paintTo(makeFakeBB(), 0, 0)
assert_eq(hitById(offline_hub, "retry") ~= nil, true, "offline shelf exposes retry hit")
assert_eq(hitById(offline_hub, "tab:queue") ~= nil, true, "offline shelf keeps queue tab accessible")

local search_hub_link = SkoobHub:new({
    connected = true,
    active_tab = "search",
    search = { query = "Duna", items = sample_books, can_link = true },
})
search_hub_link:paintTo(makeFakeBB(), 0, 0)
assert_eq(hitById(search_hub_link, "search:prompt") ~= nil, true, "search tab has prompt hit")
assert_eq(hitById(search_hub_link, "search:act:1") ~= nil, true, "search tab has link action hit")

local prof_hub = SkoobHub:new({
    connected = true,
    active_tab = "profile",
    user = { name = "Reader", username = "reader", bio = "Sci-fi fan" },
    stats = {
        year = 2026,
        goal_pct = 60,
        goal_books = "Lidos 6 de 10",
        goal_read_pages = "1.200",
        goal_total_pages = "2.000",
        goal_current_pace = "Atual: 4 p./dia",
        goal_ideal_pace = "Ideal: 5 p./dia",
        pages_read = "1.200",
        streak = "7",
        average_rating = "4.5",
        reading_rhythm = "4 págs/dia",
        month_reads = { { title = "Jan", count = 2 }, { title = "Fev", count = 0 }, { title = "Mar", count = 3 } },
    },
})
prof_hub:paintTo(makeFakeBB(), 0, 0)
assert_eq(prof_hub.max_scroll >= 0, true, "profile computes max_scroll")

local queue_empty_hub = SkoobHub:new({
    connected = true,
    active_tab = "queue",
    outbox = {},
    pending_count = 0,
})
queue_empty_hub:paintTo(makeFakeBB(), 0, 0)
assert_eq(hitById(queue_empty_hub, "open_settings") ~= nil, true, "empty queue exposes settings shortcut")

local queue_hub = SkoobHub:new({
    connected = true,
    active_tab = "queue",
    outbox = {
        { kind = "progress", edition_id = 1, title = "1984", value = "p. 120" },
        { kind = "rating", edition_id = 2, title = "Duna", value = "5 ★" },
    },
    pending_count = 2,
})
queue_hub:paintTo(makeFakeBB(), 0, 0)
assert_eq(hitById(queue_hub, "queue:flush") ~= nil, true, "non-empty queue exposes flush button")

local detail_closed = false
local detail_hub = SkoobHub:new({
    connected = true,
    return_to_reader = true,
    page_stack = {
        {
            name = "book_detail",
            data = {
                book = sample_books[1],
                details = { title = "1984", author = "George Orwell", about = "<p>" .. string.rep("Big Brother is watching you. ", 20) .. "</p>" },
                history = {
                    { date = "21/12/2026", history = { progress = 33, pages_count = "110 / 336" }, text = "Final incrível!", is_spoiler = true },
                },
                is_linked = true,
                progress_pct = 0.33,
                expanded = false,
                revealed_spoilers = {},
            },
        },
    },
    status_label_fn = function(k) return k end,
    on_close = function() detail_closed = true end,
})
detail_hub:paintTo(makeFakeBB(), 0, 0)
assert_eq(hitById(detail_hub, "header:back") ~= nil, true, "detail sub-page has back button")
assert_eq(hitById(detail_hub, "spoiler:1") ~= nil, true, "detail masks spoiler with tappable target")
hitById(detail_hub, "spoiler:1").callback()
assert_eq(detail_hub.page_stack[1].data.revealed_spoilers[1], true, "tapping spoiler reveals entry")
local syn_btn = hitById(detail_hub, "detail:synopsis_toggle")
assert_eq(syn_btn ~= nil, true, "long synopsis exposes expand toggle")
syn_btn.callback()
assert_eq(detail_hub.page_stack[1].data.expanded, true, "synopsis toggle expands text")

detail_hub:onSwipeHub(nil, { direction = "east", pos = { x = 40, y = 400 } })
assert_eq(detail_closed, true, "east swipe from left third pops direct detail and closes hub")

local stack_hub = SkoobHub:new({ connected = true, active_tab = "shelf" })
stack_hub:pushPage("settings", { rows = { { key = "auto_sync", kind = "toggle", label = "Auto-sync", value_bool = true } } })
stack_hub:paintTo(makeFakeBB(), 0, 0)
assert_eq(hitById(stack_hub, "setting:auto_sync") ~= nil, true, "settings page exposes toggle hit")
local popped = stack_hub:popPage()
assert_eq(popped, true, "popPage returns true when sub-page popped")
assert_eq(#stack_hub.page_stack, 0, "popPage returns to root tab")

scheduled_tasks = {}
unscheduled_tasks = {}
local cov_hub = SkoobHub:new({
    connected = true,
    active_tab = "shelf",
    get_cover_fn = function() return nil end,
    download_cover_fn = function() return true end,
})
cov_hub:enqueueMissingCovers({ { edition_id = 10, cover_filename = "https://example.com/a.jpg" } })
assert_eq(#scheduled_tasks, 1, "enqueueMissingCovers schedules background tick")
cov_hub:onCloseWidget()
assert_eq(#unscheduled_tasks, 1, "onCloseWidget cancels pending cover queue task")

screen_w, screen_h = h_prev_w, h_prev_h
end

-- Final review regression tests (Critical + Important)
do
local orig_img_new_rev = package.loaded["ui/widget/imagewidget"].new
local captured_img_opts = nil
local freed_caller_img = false
package.loaded["ui/widget/imagewidget"].new = function(_self, o)
    captured_img_opts = o
    return {
        _bb = {
            _inverted = false,
            copy = function(s) return s end,
            getWidth = function() return 4 end,
            getHeight = function() return 4 end,
            invertRect = function(s) s._inverted = true end,
        },
        _is_straight_alpha = true,
        _render = function() end,
        paintTo = function() end,
        free = function()
            if o.image_disposable ~= false and o.image ~= nil then
                freed_caller_img = true
            end
        end,
    }
end
Canvas.clearCache()
Canvas.cover(makeFakeBB(), nil, { fake = true }, "Test", 0, 0, 80, 120, Theme.palette())
assert_eq(captured_img_opts.image_disposable, false, "caller cover image sets image_disposable=false")
assert_eq(freed_caller_img, false, "caller cover image is not freed")

local av_bb = makeFakeBB()
Canvas.avatar(av_bb, "/tmp/av_test.jpg", "Reader", 0, 0, 64, Theme.palette())
local filled_rrect_over_avatar = false
for _i, op in ipairs(av_bb._ops) do
    if op.op == "rrect" and op.w == 64 and op.h == 64 then
        filled_rrect_over_avatar = true
    end
end
assert_eq(filled_rrect_over_avatar, false, "avatar does not paint solid filled circle over image")

local inv_bb_ok = false
package.loaded["ui/widget/imagewidget"].new = function(_self, o)
    local w = {
        _bb = {
            copy = function(s) return s end,
            getWidth = function() return 4 end,
            getHeight = function() return 4 end,
            invertRect = function() inv_bb_ok = true end,
        },
        _is_straight_alpha = true,
        _render = function() end,
        paintTo = function() end,
    }
    return w
end
Canvas.clearCache()
Canvas.icon(makeFakeBB(), "sync", 0, 0, 20, { pal = Theme.palette(), invert = true })
assert_eq(inv_bb_ok, true, "inverted icon inverts rendered _bb in day mode")
package.loaded["ui/widget/imagewidget"].new = orig_img_new_rev

color_mode = false
night_mode = true
hw_invert_mode = true
local hwn = Theme.palette()
assert_eq(hwn.bg, "#FFFFFF", "e-ink HW-inverted night mode avoids double inversion (bg stays WHITE)")
assert_eq(hwn.ink, "#000000", "e-ink HW-inverted night mode avoids double inversion (ink stays BLACK)")
hw_invert_mode = false
night_mode = false

dirty_calls = {}
local pan_pw, pan_ph = screen_w, screen_h
screen_w, screen_h = 600, 800
local pan_books = {}
for i = 1, 12 do
    pan_books[i] = { edition_id = i, title = "Book " .. i, author = "Auth " .. i, status = "reading", pages = 200 }
end
local pan_hub = SkoobHub:new({
    connected = true,
    active_tab = "shelf",
    shelf = { filter = "reading", view_mode = "list", items = pan_books, page = 1, total_pages = 1 },
})
pan_hub:paintTo(makeFakeBB(), 0, 0)
pan_hub._dragging_sb = true
local old_screen_bb = package.loaded["device"].screen.bb
package.loaded["device"].screen.bb = makeFakeBB()
pan_hub:onPanHub(nil, { pos = { x = 590, y = 400 } })
package.loaded["device"].screen.bb = old_screen_bb
screen_w, screen_h = pan_pw, pan_ph
assert_eq(#dirty_calls > 0 and dirty_calls[1].widget == nil, true, "onPanHub uses nil widget for fast partial refresh")

local ret_hub = SkoobHub:new({
    connected = true,
    return_to_reader = true,
    page_stack = { { name = "book_detail", data = { book = sample_books[1] } } },
})
ret_hub:paintTo(makeFakeBB(), 0, 0)
hitById(ret_hub, "tab:shelf").callback()
assert_eq(ret_hub.return_to_reader, false, "switching navbar tab clears return_to_reader")

do
local real_q_bb = makeFakeBB()
local real_q_hub = SkoobHub:new({
    connected = true,
    active_tab = "queue",
    outbox = {
        { type = "progress", edition_id = 1, progress_type = "pages", progress_value = 120, text = "Bom cap!" },
        { type = "rating", edition_id = 2, rating = 4 },
    },
    pending_count = 2,
})
real_q_hub:paintTo(real_q_bb, 0, 0)
local saw_pg, saw_rating = false, false
for _i, op in ipairs(real_q_bb._ops) do
    if op.op == "text" and tostring(op.text):find("120") then saw_pg = true end
    if op.op == "text" and tostring(op.text):find("4 ★") then saw_rating = true end
end
assert_eq(saw_pg and saw_rating, true, "queue tab renders real sync outbox progress and rating fields")
end

closed_widgets = {}
local h1 = plugin:openHub({ tab = "shelf" })
local h2 = plugin:openHub({ tab = "profile" })
local closed_h1 = false
for _i, cw in ipairs(closed_widgets) do
    if cw == h1 then closed_h1 = true end
end
assert_eq(closed_h1, true, "openHub closes previous active_hub before showing new one")
assert_eq(plugin.active_hub, h2, "active_hub points to newest hub")
end

do
local ok_ffi, ffi = pcall(require, "ffi")
if ok_ffi and ffi then
    ffi.cdef[[ typedef struct { uint8_t r; } skoob_test_color_t; ]]
    local TestColor = ffi.metatype("skoob_test_color_t", {
        __eq = function(self, color)
            return self.r == color.r
        end,
    })
    local c_black = TestColor(0)
    local c_white = TestColor(255)
    local c_gray = TestColor(128)
    local cdata_bb = makeFakeBB()
    cdata_bb.paintRoundedRect = function() end
    cdata_bb.paintRoundedRectRGB32 = function() end

    Canvas.box(cdata_bb, 0, 0, 80, 32, { background = c_black, border = false, radius = 8 })
    Canvas.box(cdata_bb, 0, 0, 80, 32, { background = c_black, border = true, border_color = c_white, radius = 8 })
    Canvas.box(cdata_bb, 0, 0, 80, 32, { background = c_black, border = true, border_color = c_white, radius = 0 })
    Canvas.box(cdata_bb, 0, 0, 80, 32, { background = nil, border = true, border_color = c_white, radius = 8 })

    local cdata_pal = {
        accent = c_black,
        accent_soft = c_white,
        accent_text = c_white,
        bg = c_white,
        surface = c_white,
        surface_alt = c_white,
        ink = c_black,
        text = c_black,
        muted = c_gray,
        text_muted = c_gray,
        soft = c_gray,
        track = c_gray,
        border = c_black,
        border_strong = c_black,
        button_bg = c_black,
        button_text = c_white,
        fill = c_black,
        badge_bg = c_white,
        badge_fg = c_black,
        badge_border = c_black,
        star = c_black,
        chart_bar = c_black,
        chart_empty = c_gray,
        is_color = false,
        is_night = false,
    }
    Canvas.pill(cdata_bb, 0, 0, 120, 36, "Lendo", { active = true, pal = cdata_pal })

    local orig_accent = package.loaded["common/ui/accent"]
    package.loaded["common/ui/accent"] = {
        isEnabled = function() return true end,
        color = function() return c_black end,
        foreground = function() return c_white end,
    }
    local zen_pal = Theme.palette()
    package.loaded["common/ui/accent"] = orig_accent
    assert_eq(zen_pal.button_bg.r, 0, "Theme.palette handles FFI cdata ZenOS accent bg without __eq nil crash")
    assert_eq(zen_pal.button_text.r, 255, "Theme.palette handles FFI cdata ZenOS accent fg without __eq nil crash")

    Canvas.cover(cdata_bb, nil, c_gray, "Capa", 0, 0, 60, 90, cdata_pal)
    local fake_covers = Covers:new("/tmp")
    local got_img = fake_covers:localCoverImage({ document = { getCoverPageImage = function() return c_gray end } })
    assert_eq(got_img and got_img.r == 128, true, "Covers:localCoverImage handles FFI cdata image without __eq nil crash")
end
end

do
local orig_scale = package.loaded["device"].screen.scaleBySize
local orig_size_fn = package.loaded["ui/rendertext"].sizeUtf8Text
local orig_w, orig_h = screen_w, screen_h
screen_w, screen_h = 600, 800
package.loaded["device"].screen.scaleBySize = function(_self, v) return v * 0.82 end
package.loaded["ui/rendertext"].sizeUtf8Text = function(_self, _x, max_w, face, text, _kern, bold)
    local n = 0
    for _ in tostring(text or ""):gmatch("[%z\1-\127\194-\244][\128-\191]*") do n = n + 1 end
    local cw = bold and 11 or 9
    return { x = math.min(max_w or 9999, n * cw), y = face and face.size or 16 }
end

local tb_bb = makeFakeBB()
local tb_hub = SkoobHub:new({
    connected = true,
    active_tab = "shelf",
    shelf = { filter = "want_to_read", sort = "default", view_mode = "grid", items = sample_books, page = 1, total_pages = 1 },
})
tb_hub:paintTo(tb_bb, 0, 0)

local saw_want, saw_sort, saw_search, saw_ell = false, false, false, false
for _i, op in ipairs(tb_bb._ops) do
    if op.op == "text" then
        local txt = tostring(op.text or "")
        if txt == "Quero ler" then saw_want = true end
        if txt == "Ordenar" then saw_sort = true end
        if txt == "Buscar" then saw_search = true end
        if txt:find("…") then saw_ell = true end
    end
end
assert_eq(saw_want, true, "600px toolbar renders full 'Quero ler' label without truncation")
assert_eq(saw_sort, true, "600px toolbar renders full 'Ordenar' label without truncation")
assert_eq(saw_search, true, "600px toolbar renders full 'Buscar' label without truncation")
assert_eq(saw_ell, false, "600px toolbar has no ellipsized pill labels")

local close_called = false
tb_hub.on_close = function() close_called = true end
tb_hub:paintTo(makeFakeBB(), 0, 0)
local hclose = hitById(tb_hub, "header:close")
assert_eq(hclose ~= nil, true, "root hub header has visible close button")
hclose.callback()
assert_eq(close_called, true, "tapping header:close closes hub")

local shown_sheets = {}
local orig_show = package.loaded["ui/uimanager"].show
package.loaded["ui/uimanager"].show = function(_self, w) shown_sheets[#shown_sheets + 1] = w end
local menu_hub = plugin:openHub({ tab = "shelf" })
menu_hub.on_header_menu()
package.loaded["ui/uimanager"].show = orig_show
local last_sheet = shown_sheets[#shown_sheets]
local has_close_action = false
local close_act = nil
for _i, a in ipairs(last_sheet and last_sheet.actions or {}) do
    if a.id == "close" then
        has_close_action = true
        close_act = a
    end
end
assert_eq(has_close_action, true, "header menu includes close action to exit Skoob panel")
closed_widgets = {}
close_act.callback()
local hub_closed_by_menu = false
for _i, cw in ipairs(closed_widgets) do
    if cw == menu_hub then hub_closed_by_menu = true end
end
assert_eq(hub_closed_by_menu, true, "header menu close action closes hub")

package.loaded["device"].screen.scaleBySize = orig_scale
package.loaded["ui/rendertext"].sizeUtf8Text = orig_size_fn
screen_w, screen_h = orig_w, orig_h
end

do
local orig_scale = package.loaded["device"].screen.scaleBySize
local orig_size_fn = package.loaded["ui/rendertext"].sizeUtf8Text
local orig_w, orig_h = screen_w, screen_h
screen_w, screen_h = 600, 800
package.loaded["device"].screen.scaleBySize = function(_self, v) return v * 0.82 end
package.loaded["ui/rendertext"].sizeUtf8Text = function(_self, _x, max_w, face, text, _kern, bold)
    local n = 0
    for _ in tostring(text or ""):gmatch("[%z\1-\127\194-\244][\128-\191]*") do n = n + 1 end
    local cw = bold and 9 or 8
    return { x = math.min(max_w or 9999, n * cw), y = face and face.size or 16 }
end

local pop_bb = makeFakeBB()
local pop_full = SkoobPopup:new({
    connected = true,
    user_label = "Pedro",
    link = { edition_id = 1, title = "1984", author = "George Orwell", status = "reading", rating = 0, synced_at = os.time() },
    status_label = "Lendo",
    percent = 0.12,
    pending_count = 0,
})
pop_full:paintTo(pop_bb, 0, 0)

local saw_reading, saw_sync, bad_ell = false, false, false
for _i, op in ipairs(pop_bb._ops) do
    if op.op == "text" then
        local txt = tostring(op.text or "")
        if txt == "Lendo" then saw_reading = true end
        if txt == "Sincronizar" then saw_sync = true end
        if txt:find("…") and (txt:find("^Len") or txt:find("^Sincroniz")) then bad_ell = true end
    end
end
assert_eq(saw_reading, true, "popup renders full 'Lendo' status badge without truncation")
assert_eq(saw_sync, true, "popup renders full 'Sincronizar' circle label without truncation")
assert_eq(bad_ell, false, "popup does not ellipsize 'Lendo' or 'Sincronizar'")

package.loaded["device"].screen.scaleBySize = orig_scale
package.loaded["ui/rendertext"].sizeUtf8Text = orig_size_fn
screen_w, screen_h = orig_w, orig_h
end

-- Magic-link / passwordless login tests
do
local LinkLogin = require("skoob_link_login")
local FAKE_HEX = string.rep("a1b2c3d4", 8) -- 64 hex chars

-- extractEmailToken
assert_eq(Api.extractEmailToken("https://skoob.com.br/pt/login?emailToken=" .. FAKE_HEX), FAKE_HEX, "extract emailToken query")
assert_eq(Api.extractEmailToken("https://skoob.com.br/pt/login?foo=1&emailToken=" .. FAKE_HEX .. "&bar=2"), FAKE_HEX, "extract emailToken middle param")
assert_eq(Api.extractEmailToken("https://skoob.com.br/pt/login#emailToken=" .. FAKE_HEX), FAKE_HEX, "extract emailToken fragment")
assert_eq(Api.extractEmailToken("https://skoob.com.br/pt/login?token=" .. FAKE_HEX), FAKE_HEX, "extract token fallback query")
assert_eq(Api.extractEmailToken("skoob://request-auth/" .. FAKE_HEX), FAKE_HEX, "extract skoob request-auth deeplink")
assert_eq(Api.extractEmailToken("https://skoob.com.br/pt/sso?link=skoob%3A%2F%2Frequest-auth%2F" .. FAKE_HEX), FAKE_HEX, "extract nested sso link deeplink")
assert_eq(Api.extractEmailToken("https://skoob.com.br/pt/sso?link=https%3A%2F%2Fskoob.com.br%2Fpt%2Flogin%3FemailToken%3D" .. FAKE_HEX), FAKE_HEX, "extract nested sso emailToken url")
assert_eq(Api.extractEmailToken("https://skoob.com.br/pt/sso?link=skoob%3A%2F%2Fother%2F" .. FAKE_HEX), nil, "reject unrelated nested deeplink")
assert_eq(Api.extractEmailToken("  " .. FAKE_HEX .. "  "), FAKE_HEX, "extract raw trimmed hex token")
assert_eq(Api.extractEmailToken("https://url1043.skoob.com.br/ls/click?upn=abc123"), nil, "sendgrid redirect url returns nil without resolving")
assert_eq(Api.extractEmailToken(""), nil, "empty token returns nil")
assert_eq(Api.extractEmailToken("hello world"), nil, "whitespace text returns nil")

-- resolveEmailToken (SendGrid HEAD redirect=false, SSRF guard, no auth header leak)
local seen_reqs = {}
local ll_settings = makeMemSettings()
ll_settings:setTokens(VALID_JWT, VALID_JWT, "42")
local ll_api = Api:new(ll_settings, function() end, {
    now = function() return 1000 end,
    http_request = function(req)
        seen_reqs[#seen_reqs + 1] = req
        if req.url:find("url1043%.skoob%.com%.br") then
            return 1, 302, { Location = "https://skoob.com.br/pt/login?emailToken=" .. FAKE_HEX }
        end
        if req.url:find("v2/user/request%-token") then
            return 1, 204
        end
        if req.url:find("v2/user/signin") then
            req.sink('{"token":"' .. VALID_JWT .. '","refresh_token":"ref","id":"42"}')
            return 1, 200
        end
        return 1, 404
    end,
})

local tok, terr = ll_api:resolveEmailToken(FAKE_HEX)
assert_eq(tok, FAKE_HEX, "resolveEmailToken returns raw token directly")
assert_eq(terr, nil, "resolveEmailToken raw token has no error")
assert_eq(#seen_reqs, 0, "resolveEmailToken makes no HTTP request for raw token")

local bad_tok, bad_err = ll_api:resolveEmailToken("https://evil.example.com/ls/click?upn=abc")
assert_eq(bad_tok, nil, "resolveEmailToken rejects non-skoob host")
assert_eq(bad_err, "invalid_link", "resolveEmailToken returns invalid_link for non-skoob host")
assert_eq(#seen_reqs, 0, "resolveEmailToken makes no HTTP request for non-skoob host")

local res_tok, res_err = ll_api:resolveEmailToken("https://url1043.skoob.com.br/ls/click?upn=abc")
assert_eq(res_tok, FAKE_HEX, "resolveEmailToken extracts emailToken from 302 Location")
assert_eq(res_err, nil, "resolveEmailToken SendGrid redirect has no error")
assert_eq(seen_reqs[1].method, "HEAD", "resolveEmailToken uses HEAD")
assert_eq(seen_reqs[1].redirect, false, "resolveEmailToken disables auto redirect")
assert_eq(seen_reqs[1].headers["authorization"], nil, "resolveEmailToken never leaks authorization header")
assert_eq(seen_reqs[1].headers["x-device-id"], nil, "resolveEmailToken does not send device id to redirect")

-- requestLoginLink
local rl_data, rl_status, rl_err = ll_api:requestLoginLink("user@example.com")
assert_eq(rl_status, 204, "requestLoginLink returns 204")
assert_eq(rl_err, nil, "requestLoginLink no error on 204")
assert_eq(rl_data ~= nil, true, "requestLoginLink returns non-nil table")
assert_eq(seen_reqs[2].method, "POST", "requestLoginLink uses POST")
assert_eq(seen_reqs[2].url:find("v2/user/request%-token") ~= nil, true, "requestLoginLink calls v2/user/request-token")

-- signInByToken
local si_settings = makeMemSettings()
local si_api = Api:new(si_settings, function() end, {
    now = function() return 1000 end,
    http_request = function(req)
        seen_reqs[#seen_reqs + 1] = req
        req.sink('{"token":"' .. VALID_JWT .. '","refresh_token":"ref","id":"42"}')
        return 1, 200
    end,
})
local si_data, si_status, si_err = si_api:signInByToken(FAKE_HEX)
assert_eq(si_status, 200, "signInByToken returns 200")
assert_eq(si_err, nil, "signInByToken has no error")
assert_eq(si_data.id, "42", "signInByToken returns user id")
assert_eq(si_settings:accessToken(), VALID_JWT, "signInByToken stores access token")
assert_eq(si_settings:refreshToken(), "ref", "signInByToken stores refresh token")

-- LinkLogin helpers and request lifecycle
assert_eq(
    LinkLogin.parseFormLink("link=https%3A%2F%2Furl1043.skoob.com.br%2Fls%2Fclick%3Fupn%3Da+b"),
    "https://url1043.skoob.com.br/ls/click?upn=a b",
    "parseFormLink decodes url-encoded link and plus"
)
assert_eq(LinkLogin.parseFormLink("link=   "), nil, "parseFormLink rejects blank")
assert_eq(LinkLogin.parseFormLink("other=1"), nil, "parseFormLink rejects missing link field")

local sent_http = {}
local server_closed = false
local client_closed = false
local received_link = nil
local fake_client = {
    step = 0,
    settimeout = function() end,
    receive = function(_self, pattern)
        if pattern == "*l" then
            _self.step = _self.step + 1
            local lines = {
                "POST /TESTNONCE HTTP/1.1",
                "Host: 192.168.1.5:12345",
                "Content-Type: application/x-www-form-urlencoded",
                "Content-Length: 55",
                "",
            }
            return lines[_self.step]
        end
        return "link=https%3A%2F%2Fskoob.com.br%2Fpt%2Flogin%3FemailToken%3D1234"
    end,
    send = function(_self, data)
        sent_http[#sent_http + 1] = data
        return #data
    end,
    close = function() client_closed = true end,
}
local fake_server = {
    bind = function() return 1 end,
    listen = function() return 1 end,
    settimeout = function() end,
    getsockname = function() return "0.0.0.0", 54321 end,
    accept = function() return fake_client end,
    close = function() server_closed = true end,
}
local scheduled = {}
local fake_ui = {
    scheduleIn = function(_self, _delay, fn) scheduled[#scheduled + 1] = fn end,
    unschedule = function(_self, _fn) end,
}
local fake_socket = {
    tcp = function() return fake_server end,
    udp = function()
        return {
            setpeername = function() end,
            getsockname = function() return "192.168.1.5" end,
            close = function() end,
        }
    end,
}

local srv = LinkLogin:new({
    socket = fake_socket,
    ui_manager = fake_ui,
    nonce = "TESTNONCE",
    now = function() return 100 end,
})
local local_url, start_err = srv:start(function(link) received_link = link end)
assert_eq(local_url, "http://192.168.1.5:54321/TESTNONCE", "LinkLogin returns expected local URL")
assert_eq(start_err, nil, "LinkLogin starts cleanly")
scheduled[1]()
assert_eq(received_link, "https://skoob.com.br/pt/login?emailToken=1234", "LinkLogin receives decoded link")
assert_eq(client_closed, true, "LinkLogin closes client socket")
assert_eq(server_closed, true, "LinkLogin closes server socket after receiving link")
assert_eq((sent_http[1] or ""):find("200 OK") ~= nil, true, "LinkLogin replies 200 OK")
end

-- showLinkReceiver passes explicit square width/height to QRMessage (required on KOReader v2026.07.2)
do
local qr_opts = nil
local orig_qr_preload = package.preload["ui/widget/qrmessage"]
local orig_qr_loaded = package.loaded["ui/widget/qrmessage"]
local orig_sock_preload = package.preload["socket"]
local orig_sock_loaded = package.loaded["socket"]
local orig_w_qr, orig_h_qr = screen_w, screen_h
screen_w, screen_h = 600, 800
package.loaded["ui/widget/qrmessage"] = nil
package.preload["ui/widget/qrmessage"] = function()
    return {
        new = function(_self, opts)
            qr_opts = opts
            return { onCloseWidget = function() end }
        end,
    }
end
package.loaded["socket"] = nil
package.preload["socket"] = function()
    return {
        tcp = function()
            return {
                bind = function() return 1 end,
                listen = function() return 1 end,
                settimeout = function() end,
                getsockname = function() return "0.0.0.0", 54321 end,
                accept = function() return nil end,
                close = function() end,
            }
        end,
        udp = function()
            return {
                setpeername = function() end,
                getsockname = function() return "192.168.1.5" end,
                close = function() end,
            }
        end,
    }
end
local orig_next_tick = package.loaded["ui/uimanager"].nextTick
package.loaded["ui/uimanager"].nextTick = function(_self, fn) if fn then fn() end end
local SkoobMod = require("main")
local s_inst = setmetatable({ link_login = nil }, { __index = SkoobMod })
s_inst:showLinkReceiver("user@example.com")
s_inst:stopLinkLogin()
assert_eq(qr_opts ~= nil, true, "showLinkReceiver opens QRMessage")
assert_eq(qr_opts.width, 468, "QRMessage width scaled to 78% of min screen dimension")
assert_eq(qr_opts.height, 468, "QRMessage height matches width")
package.loaded["ui/uimanager"].nextTick = orig_next_tick
package.preload["ui/widget/qrmessage"] = orig_qr_preload
package.loaded["ui/widget/qrmessage"] = orig_qr_loaded
package.preload["socket"] = orig_sock_preload
package.loaded["socket"] = orig_sock_loaded
screen_w, screen_h = orig_w_qr, orig_h_qr
end

-- Kindle firewall rules opened on start and closed exactly once on stop
do
local fw_cmds = {}
local LinkLogin = require("skoob_link_login")
local srv_fw = LinkLogin:new({
    is_kindle = true,
    exec = function(cmd) fw_cmds[#fw_cmds + 1] = cmd end,
    socket = {
        tcp = function()
            return {
                bind = function() return 1 end,
                listen = function() return 1 end,
                settimeout = function() end,
                getsockname = function() return "0.0.0.0", 43210 end,
                accept = function() return nil end,
                close = function() end,
            }
        end,
        udp = function()
            return {
                setpeername = function() end,
                getsockname = function() return "192.168.1.5" end,
                close = function() end,
            }
        end,
    },
    ui_manager = { scheduleIn = function() end, unschedule = function() end },
    nonce = "FWNONCE",
})
local fw_url = srv_fw:start(function() end)
assert_eq(fw_url, "http://192.168.1.5:43210/FWNONCE", "Kindle LinkLogin starts")
assert_eq(#fw_cmds, 2, "Kindle opens INPUT and OUTPUT iptables rules")
assert_eq(fw_cmds[1]:find("%-I INPUT %-p tcp %-%-dport 43210") ~= nil, true, "INPUT rule uses bound port")
assert_eq(fw_cmds[2]:find("%-I OUTPUT %-p tcp %-%-sport 43210") ~= nil, true, "OUTPUT rule uses bound port")
srv_fw:stop()
srv_fw:stop()
assert_eq(#fw_cmds, 4, "Kindle removes iptables rules once on stop (idempotent)")
assert_eq(fw_cmds[3]:find("%-D INPUT %-p tcp %-%-dport 43210") ~= nil, true, "INPUT rule removed on stop")
assert_eq(fw_cmds[4]:find("%-D OUTPUT %-p tcp %-%-sport 43210") ~= nil, true, "OUTPUT rule removed on stop")
end

-- Remember login settings & HTML instructions
do
local rl_settings = makeMemSettings()
local rem, em, pw = rl_settings:savedLogin()
assert_eq(rem, false, "remember login defaults off")
assert_eq(em, "", "saved email defaults empty")
assert_eq(pw, "", "saved password defaults empty")

rl_settings:setSavedLogin("reader@example.com", "secret-pass")
rem, em, pw = rl_settings:savedLogin()
assert_eq(rem, true, "remember login enabled")
assert_eq(em, "reader@example.com", "saved email returned")
assert_eq(pw, "secret-pass", "saved password returned")

rl_settings:disconnect()
rem, em, pw = rl_settings:savedLogin()
assert_eq(rem, false, "disconnect clears remember login")
assert_eq(em, "", "disconnect clears saved email")
assert_eq(pw, "", "disconnect clears saved password")

local LinkLogin = require("skoob_link_login")
local srv_html = LinkLogin:new({
    socket = { tcp = function() end, udp = function() end },
    ui_manager = { scheduleIn = function() end, unschedule = function() end },
    nonce = "HTMLNONCE",
})
local html = srv_html:formPage()
assert_eq(html:find("Acessar minha conta", 1, true) ~= nil, true, "HTML form mentions Acessar minha conta button")
end

-- Z-Library integration tests
;(function()
local z_settings = makeMemSettings()
assert_eq(z_settings:isEnabled("zlibrary_enabled", false), false, "zlibrary integration disabled by default")
assert_eq(z_settings:zlibraryMode(), "search", "zlibrary mode defaults to search")
z_settings:setZlibraryMode("download")
assert_eq(z_settings:zlibraryMode(), "download", "zlibrary mode persists download")
z_settings:setZlibraryMode("invalid")
assert_eq(z_settings:zlibraryMode(), "download", "invalid zlibrary mode ignored")

local SkoobZlib = require("skoob_zlibrary")

-- buildQueries prefers ISBN-13, falls back to ISBN-10, then title + author
local q1 = SkoobZlib.buildQueries(
    { title = "Duna", author = "Frank Herbert" },
    { title = "Duna", author = "Frank Herbert", isbn13 = "978-8576573135", isbn10 = "857657313X" }
)
assert_eq(#q1, 2, "buildQueries returns isbn and title+author")
assert_eq(q1[1], "9788576573135", "buildQueries cleans ISBN-13 first")
assert_eq(q1[2], "Duna Frank Herbert", "buildQueries adds title+author fallback")

local q2 = SkoobZlib.buildQueries(
    { title = "1984", author = "George Orwell" },
    { isbn10 = "853591484-6" }
)
assert_eq(q2[1], "8535914846", "buildQueries falls back to cleaned ISBN-10")
assert_eq(q2[2], "1984 George Orwell", "buildQueries keeps title+author fallback")

local q3 = SkoobZlib.buildQueries({ title = "O Hobbit", author = "" }, nil)
assert_eq(#q3, 1, "buildQueries handles missing author and details")
assert_eq(q3[1], "O Hobbit", "buildQueries returns title only")

-- findInstance detects by methods regardless of localized plugin name
local fake_zlib = {
    name = "Biblioteca Z (localizado)",
    performSearch = function() end,
    downloadBook = function() end,
    displaySearchResults = function() end,
    login = function() end,
}
local fake_ui = { { name = "other" }, fake_zlib }
assert_eq(SkoobZlib.findInstance(fake_ui), fake_zlib, "findInstance locates zlibrary child without relying on name")
assert_eq(SkoobZlib.findInstance({ { name = "other" } }), nil, "findInstance returns nil when absent")

-- Fake Z-Library modules for searchAndAct
local searches = {}
local displayed = nil
local downloaded = nil
local login_called = false
local history_added = {}
local notifications = {}
local manual_search_query = nil

local function makeZlibDeps(opts)
    opts = opts or {}
    searches = {}
    displayed = nil
    downloaded = nil
    login_called = false
    history_added = {}
    notifications = {}
    manual_search_query = nil
    local inst = {
        name = "Z-library",
        performSearch = function() end,
        displaySearchResults = function(_self, results, q)
            displayed = { results = results, query = q, state = {
                current_search_query = _self.current_search_query,
                current_search_content_type = _self.current_search_content_type,
                current_search_filters = _self.current_search_filters,
                current_search_api_page_loaded = _self.current_search_api_page_loaded,
                all_search_results_data = _self.all_search_results_data,
                has_more_api_results = _self.has_more_api_results,
            } }
        end,
        downloadBook = function(_self, book)
            downloaded = book
        end,
        login = function(_self, cb)
            login_called = true
            if opts.on_login then opts.on_login(cb) end
        end,
    }
    local api_mod = {
        search = function(query, uid, ukey, langs, exts, order, page, ctype)
            searches[#searches + 1] = {
                query = query, uid = uid, ukey = ukey,
                langs = langs, exts = exts, order = order, page = page, ctype = ctype,
            }
            if opts.search_fn then return opts.search_fn(query) end
            return { results = {} }
        end,
    }
    local cfg_mod = {
        hasCredentials = function() return opts.has_creds ~= false end,
        getUserSession = function() return { user_id = "u1", user_key = "k1" } end,
        getSearchLanguages = function() return { "portuguese" } end,
        getSearchExtensions = function() return { "epub" } end,
        getSearchOrder = function() return { "popular" } end,
        getSearchContentType = function() return "book" end,
        addSearchHistory = function(q) history_added[#history_added + 1] = q end,
    }
    local ui_mod = {
        showSearchDialog = function(_inst, q) manual_search_query = q end,
    }
    return { inst }, { api = api_mod, config = cfg_mod, ui = ui_mod }
end

-- Offline short-circuit
do
    local ui_tree, deps = makeZlibDeps()
    local res = SkoobZlib.searchAndAct(ui_tree, { title = "Duna", author = "Frank Herbert" }, nil, {
        mode = "search",
        offline = true,
        deps = deps,
    })
    assert_eq(res.ok, false, "offline returns ok=false")
    assert_eq(res.reason, "offline", "offline reason reported")
    assert_eq(#searches, 0, "offline performs no api search")
end

-- Not installed short-circuit
do
    local res = SkoobZlib.searchAndAct({}, { title = "Duna" }, nil, {
        mode = "search",
        offline = false,
        deps = {},
    })
    assert_eq(res.ok, false, "missing plugin returns ok=false")
    assert_eq(res.reason, "not_installed", "missing plugin reason reported")
end

-- Missing credentials triggers Z-Library login and resumes on success
do
    local authed = false
    local ui_tree, deps = makeZlibDeps({
        has_creds = false,
        on_login = function(cb)
            authed = true
            cb(true)
        end,
        search_fn = function(q)
            return { results = { { id = 99, hash = "h99", title = q } } }
        end,
    })
    deps.config.hasCredentials = function() return authed end
    local res = SkoobZlib.searchAndAct(ui_tree, { title = "Duna", author = "Frank Herbert" }, nil, {
        mode = "search",
        offline = false,
        deps = deps,
        notify = function(msg) notifications[#notifications + 1] = msg end,
    })
    assert_eq(login_called, true, "missing credentials invokes Z-Library login")
    assert_eq(res.reason, "auth_required", "initial call reports auth_required")
    assert_eq(displayed ~= nil and displayed.query == "Duna Frank Herbert", true, "resumes search after login")
end

-- ISBN empty falls back to title+author and opens search results with filters
do
    local ui_tree, deps = makeZlibDeps({
        search_fn = function(q)
            if q == "9788576573135" then return { results = {} } end
            return { results = { { id = 1, hash = "h1", title = "Duna", format = "epub" } } }
        end,
    })
    local res = SkoobZlib.searchAndAct(
        ui_tree,
        { title = "Duna", author = "Frank Herbert" },
        { isbn13 = "978-8576573135" },
        { mode = "search", offline = false, deps = deps }
    )
    assert_eq(res.ok, true, "fallback search succeeds")
    assert_eq(res.action, "search", "search mode opens results")
    assert_eq(#searches, 2, "ISBN checked first then title+author")
    assert_eq(searches[1].query, "9788576573135", "first query is ISBN")
    assert_eq(searches[1].langs[1], "portuguese", "reuses Z-Library language filter")
    assert_eq(searches[1].exts[1], "epub", "reuses Z-Library extension filter")
    assert_eq(searches[2].query, "Duna Frank Herbert", "second query is title+author")
    assert_eq(displayed.query, "Duna Frank Herbert", "displaySearchResults receives matched query")
    assert_eq(displayed.state.current_search_api_page_loaded, 1, "sets pagination state page=1")
    assert_eq(displayed.state.has_more_api_results, true, "enables pagination for more results")
    assert_eq(history_added[1], "Duna Frank Herbert", "adds matched query to Z-Library search history")
end

-- Auto-download mode calls downloadBook on first match
do
    local first = { id = 7, hash = "h7", title = "1984", format = "epub" }
    local ui_tree, deps = makeZlibDeps({
        search_fn = function()
            return { results = { first, { id = 8, hash = "h8", title = "1984 2", format = "pdf" } } }
        end,
    })
    local res = SkoobZlib.searchAndAct(
        ui_tree,
        { title = "1984", author = "George Orwell" },
        { isbn13 = "9788535914849" },
        { mode = "download", offline = false, deps = deps }
    )
    assert_eq(res.ok, true, "download mode succeeds")
    assert_eq(res.action, "download", "download mode returns download action")
    assert_eq(#searches, 1, "stops after ISBN hit without unnecessary fallback")
    assert_eq(downloaded, first, "downloadBook receives first search result")
end

-- No results returns no_results with title fallback_query
do
    local ui_tree, deps = makeZlibDeps({
        search_fn = function() return { results = {} } end,
    })
    local res = SkoobZlib.searchAndAct(
        ui_tree,
        { title = "Livro Raro", author = "Autor X" },
        { isbn13 = "9780000000001" },
        { mode = "search", offline = false, deps = deps }
    )
    assert_eq(res.ok, false, "no results returns ok=false")
    assert_eq(res.reason, "no_results", "no results reason reported")
    assert_eq(res.fallback_query, "Livro Raro", "fallback query uses book title for manual edit")
end

-- BookDetail always renders Download button; dimmed when zlibrary disabled, normal when enabled, and wraps 4 buttons into 2x2 on narrow screen
do
    local SkoobHub = require("skoob_hub")
    local orig_w, orig_h = screen_w, screen_h
    local orig_scale = package.loaded["device"].screen.scaleBySize
    screen_w, screen_h = 400, 800
    package.loaded["device"].screen.scaleBySize = function(_self, v) return v end

    local dl_off_cb = false
    local dl_off_bb = makeFakeBB()
    local dl_off = SkoobHub:new({
        connected = true,
        page_stack = { { name = "book_detail", data = { book = sample_books[1], is_linked = true, zlibrary_enabled = false } } },
        on_detail_download = function() dl_off_cb = true end,
    })
    dl_off:paintTo(dl_off_bb, 0, 0)
    local hb_dl_off = hitById(dl_off, "detail:download")
    assert_eq(hb_dl_off ~= nil, true, "detail shows download button even when zlibrary disabled")
    local saw_muted_dl = false
    local pal = Theme.palette()
    for _i, op in ipairs(dl_off_bb._ops) do
        if op.op == "text" and tostring(op.text) == "Baixar" and op.color == pal.muted then
            saw_muted_dl = true
        end
    end
    assert_eq(saw_muted_dl, true, "disabled download button renders with muted color")
    hb_dl_off.callback()
    assert_eq(dl_off_cb, true, "tapping dimmed download button still triggers callback")

    local dl_hit = false
    local dl_on_bb = makeFakeBB()
    local dl_on = SkoobHub:new({
        connected = true,
        page_stack = { { name = "book_detail", data = { book = sample_books[1], is_linked = true, zlibrary_enabled = true } } },
        on_detail_download = function() dl_hit = true end,
    })
    dl_on:paintTo(dl_on_bb, 0, 0)
    local hb_status = hitById(dl_on, "detail:status")
    local hb_dl = hitById(dl_on, "detail:download")
    assert_eq(hb_dl ~= nil, true, "detail shows download button when zlibrary enabled")
    assert_eq(hb_dl.y > hb_status.y, true, "4 detail action buttons wrap to 2x2 on narrow screens")
    local saw_ink_dl = false
    for _i, op in ipairs(dl_on_bb._ops) do
        if op.op == "text" and tostring(op.text) == "Baixar" and op.color == pal.ink then
            saw_ink_dl = true
        end
    end
    assert_eq(saw_ink_dl, true, "enabled download button renders with full ink color")
    hb_dl.callback()
    assert_eq(dl_hit, true, "detail download hit triggers on_detail_download")

    screen_w, screen_h = orig_w, orig_h
    package.loaded["device"].screen.scaleBySize = orig_scale
end

-- downloadBookViaZlibrary when disabled: warns if missing, prompts ConfirmBox if installed
do
    local SkoobMod = require("main")
    local orig_show = package.loaded["ui/uimanager"].show
    local shown_widgets = {}
    package.loaded["ui/uimanager"].show = function(_self, w) shown_widgets[#shown_widgets + 1] = w end

    local s_inst = setmetatable({
        settings = makeMemSettings(),
        ui = {},
        active_hub = nil,
        isOnline = function() return true end,
        notify = function(self_n, msg) self_n._last_msg = msg end,
    }, { __index = SkoobMod })

    local res_missing = s_inst:downloadBookViaZlibrary({ title = "Duna" }, nil)
    assert_eq(res_missing.reason, "not_installed", "disabled+missing returns not_installed")
    assert_eq(type(s_inst._last_msg) == "string" and s_inst._last_msg ~= "", true, "warns to install zlibrary when missing")

    s_inst.ui = { fake_zlib }
    package.loaded["zlibrary.api"] = { search = function() return { results = {} } end }
    package.loaded["zlibrary.config"] = { hasCredentials = function() return true end }
    package.loaded["zlibrary.ui"] = { showSearchDialog = function() end }
    local top_page = { name = "book_detail", data = { book = sample_books[1], zlibrary_enabled = false } }
    local hub_refreshed = false
    s_inst.active_hub = {
        currentPage = function() return top_page end,
        update = function() hub_refreshed = true end,
    }

    shown_widgets = {}
    local res_disabled = s_inst:downloadBookViaZlibrary({ title = "Duna" }, nil)
    assert_eq(res_disabled.reason, "disabled", "disabled+installed returns disabled awaiting confirmation")
    local confirm = shown_widgets[#shown_widgets]
    assert_eq(confirm ~= nil and type(confirm.ok_callback) == "function", true, "prompts ConfirmBox to enable zlibrary")
    confirm.ok_callback()
    assert_eq(s_inst.settings:isEnabled("zlibrary_enabled", false), true, "confirming enables zlibrary integration")
    assert_eq(top_page.data.zlibrary_enabled, true, "confirming updates open book_detail state")
    assert_eq(hub_refreshed, true, "confirming refreshes hub")

    package.loaded["zlibrary.api"] = nil
    package.loaded["zlibrary.config"] = nil
    package.loaded["zlibrary.ui"] = nil
    package.loaded["ui/uimanager"].show = orig_show
end

-- buildSettingsRows shows toggle always, blocks enabling when Z-Library missing, and hides mode when disabled
do
    local SkoobMod = require("main")
    local s_inst = setmetatable({
        settings = makeMemSettings(),
        ui = {},
        shelf_state = { view_mode = "grid" },
        notify = function(self_n, msg) self_n._last_msg = msg end,
    }, { __index = SkoobMod })
    local rows = s_inst:buildSettingsRows()
    local has_toggle, has_mode = false, false
    local toggle_row = nil
    for _i, r in ipairs(rows) do
        if r.key == "zlibrary_enabled" then has_toggle = true; toggle_row = r end
        if r.key == "zlibrary_mode" then has_mode = true end
    end
    assert_eq(has_toggle, true, "settings always includes zlibrary_enabled toggle")
    assert_eq(has_mode, false, "settings hides zlibrary_mode when disabled")
    toggle_row.on_tap()
    assert_eq(s_inst.settings:isEnabled("zlibrary_enabled", false), false, "cannot enable zlibrary when plugin missing")
    assert_eq(type(s_inst._last_msg) == "string" and s_inst._last_msg ~= "", true, "shows warning when plugin missing")

    s_inst.ui = { fake_zlib }
    package.loaded["zlibrary.api"] = { search = function() return { results = {} } end }
    package.loaded["zlibrary.config"] = { hasCredentials = function() return true end }
    package.loaded["zlibrary.ui"] = { showSearchDialog = function() end }
    toggle_row = nil
    for _i, r in ipairs(s_inst:buildSettingsRows()) do
        if r.key == "zlibrary_enabled" then toggle_row = r end
    end
    toggle_row.on_tap()
    assert_eq(s_inst.settings:isEnabled("zlibrary_enabled", false), true, "enables zlibrary when plugin detected")
    local mode_row = nil
    for _i, r in ipairs(s_inst:buildSettingsRows()) do
        if r.key == "zlibrary_mode" then mode_row = r end
    end
    assert_eq(mode_row ~= nil, true, "settings shows zlibrary_mode when enabled")
    mode_row.on_tap()
    assert_eq(s_inst.settings:zlibraryMode(), "download", "tapping zlibrary_mode cycles search -> download")
    package.loaded["zlibrary.api"] = nil
    package.loaded["zlibrary.config"] = nil
    package.loaded["zlibrary.ui"] = nil
end

-- Enriched BookDetail: real Skoob 5.7.1 SectionResponse synopsis, community ratings, reading time
do
    local SkoobHub = require("skoob_hub")
    local orig_w, orig_h = screen_w, screen_h
    local orig_scale = package.loaded["device"].screen.scaleBySize
    screen_w, screen_h = 600, 800
    package.loaded["device"].screen.scaleBySize = function(_self, v) return v end

    local long_syn = "<p>" .. string.rep("Charlie Gordon passa por um experimento científico. ", 10) .. "</p>"
    local rich_bb = makeFakeBB()
    local rich_hub = SkoobHub:new({
        connected = true,
        page_stack = {
            {
                name = "book_detail",
                data = {
                    book = { edition_id = 55, title = "Flores para Algernon", author = "Daniel Keyes", pages = 288, status = "want_to_read" },
                    details = {
                        title = "Flores para Algernon",
                        subtitle = "Edição comemorativa",
                        author = "Daniel Keyes",
                        pages = 288,
                        about = {
                            title = "Sobre o livro",
                            description = long_syn,
                        },
                        ratings = {
                            title = "Avaliações",
                            average_rating = 4.7,
                            total_ratings = "48.123 avaliações",
                            items = {
                                { label = "5", percentage = 76 },
                                { label = "4", percentage = 18 },
                                { label = "3", percentage = 4 },
                                { label = "2", percentage = 1 },
                                { label = "1", percentage = 1 },
                            },
                        },
                    },
                    options = {
                        calculated_reading_time = {
                            finish_pages_time_label = "4h 48m",
                        },
                    },
                    history = {},
                    expanded = false,
                },
            },
        },
    })
    rich_hub:paintTo(rich_bb, 0, 0)
    local rendered_texts = {}
    for _i, op in ipairs(rich_bb._ops) do
        if op.op == "text" and op.text ~= nil then
            rendered_texts[#rendered_texts + 1] = tostring(op.text)
        end
    end
    local joined = table.concat(rendered_texts, "\n")
    assert_eq(joined:find("4.7", 1, true) ~= nil, true, "book detail renders community average rating")
    assert_eq(joined:find("48.123 avaliações", 1, true) ~= nil, true, "book detail renders total ratings count")
    assert_eq(joined:find("76%", 1, true) ~= nil, true, "book detail renders star distribution percentages")
    assert_eq(joined:find("Tempo de leitura: 4h 48m", 1, true) ~= nil, true, "book detail renders official reading time in header")
    assert_eq(joined:find("Charlie Gordon", 1, true) ~= nil, true, "book detail renders synopsis from details.about.description table")
    assert_eq(hitById(rich_hub, "detail:synopsis_toggle") ~= nil, true, "book detail shows synopsis toggle for long table synopsis")

    -- Reading time is placed beside the cover, above the action buttons (not in a separate card below)
    local status_btn = hitById(rich_hub, "detail:status")
    local rtime_op = nil
    for _i, op in ipairs(rich_bb._ops) do
        if op.op == "text" and tostring(op.text):find("Tempo de leitura: 4h 48m", 1, true) then
            rtime_op = op
        end
    end
    assert_eq(rtime_op ~= nil and rtime_op.y < status_btn.y, true, "reading time sits with ISBN/metadata above action buttons")
    assert_eq(rtime_op ~= nil and rtime_op.x > Theme.metrics().detail_cover_w, true, "reading time sits beside the book cover")

    -- Fallback estimated reading time from page count when API omits calculated_reading_time
    local fb_bb = makeFakeBB()
    local fb_hub = SkoobHub:new({
        connected = true,
        page_stack = {
            {
                name = "book_detail",
                data = {
                    book = { edition_id = 56, title = "Duna", author = "Frank Herbert", pages = 288 },
                    details = { title = "Duna", author = "Frank Herbert", pages = 288 },
                    options = {},
                    history = {},
                },
            },
        },
    })
    fb_hub:paintTo(fb_bb, 0, 0)
    local fb_texts = {}
    for _i, op in ipairs(fb_bb._ops) do
        if op.op == "text" and op.text ~= nil then
            fb_texts[#fb_texts + 1] = tostring(op.text)
        end
    end
    local fb_joined = table.concat(fb_texts, "\n")
    assert_eq(fb_joined:find("Tempo de leitura: ~7h 12min", 1, true) ~= nil, true, "book detail estimates reading time from pages (~40 p/h)")

    -- Reading time extracted from details.about.items when present
    local ai_bb = makeFakeBB()
    local ai_hub = SkoobHub:new({
        connected = true,
        page_stack = {
            {
                name = "book_detail",
                data = {
                    book = { edition_id = 57, title = "O Hobbit", author = "J.R.R. Tolkien", pages = 336 },
                    details = {
                        title = "O Hobbit",
                        author = "J.R.R. Tolkien",
                        pages = 336,
                        about = {
                            title = "Sobre o livro",
                            description = "Uma aventura.",
                            items = {
                                { label = "ISBN-13", value = "9788595084742" },
                                { label = "Tempo de leitura", value = "6h 30m" },
                            },
                        },
                    },
                    options = {},
                    history = {},
                },
            },
        },
    })
    ai_hub:paintTo(ai_bb, 0, 0)
    local ai_texts = {}
    for _i, op in ipairs(ai_bb._ops) do
        if op.op == "text" and op.text ~= nil then
            ai_texts[#ai_texts + 1] = tostring(op.text)
        end
    end
    assert_eq(table.concat(ai_texts, "\n"):find("Tempo de leitura: 6h 30m", 1, true) ~= nil, true, "book detail reads reading time from details.about.items")

    -- reading_journey dates (e.g. 16/01/2026) must NOT be displayed as reading time; fall back to estimated hours, and use pal.ink for header metadata
    local rt_hub = SkoobHub:new({
        connected = true,
        page_stack = {
            {
                name = "book_detail",
                data = {
                    book = { edition_id = 1984, title = "1984", author = "George Orwell", pages = 336, publisher = "Ciranda Cultural" },
                    details = {
                        edition_id = 1984,
                        title = "1984",
                        author = "George Orwell",
                        pages = 336,
                        publisher = "Ciranda Cultural",
                        isbn13 = "9786555522266",
                        reading_journey = {
                            steps = { { label = "Início", value = "16/01/2026" } },
                        },
                    },
                    options = {},
                    history = {},
                },
            },
        },
    })
    rt_hub:init()
    local rt_bb = makeFakeBB()
    rt_hub:paintTo(rt_bb, 0, 0)
    local rt_pal = Theme.palette()
    local rt_texts = {}
    local pub_color, isbn_color, time_color = nil, nil, nil
    for _i, op in ipairs(rt_bb._ops) do
        if op.op == "text" and op.text ~= nil then
            local t = tostring(op.text)
            rt_texts[#rt_texts + 1] = t
            if t:find("Editora:", 1, true) then pub_color = op.color end
            if t:find("ISBN:", 1, true) then isbn_color = op.color end
            if t:find("Tempo de leitura:", 1, true) then time_color = op.color end
        end
    end
    local rt_joined = table.concat(rt_texts, "\n")
    assert_eq(rt_joined:find("16/01/2026", 1, true), nil, "reading_journey date is not shown as reading time")
    assert_eq(rt_joined:find("Tempo de leitura: ~8h 24min", 1, true) ~= nil, true, "falls back to estimated reading hours for 336 pages")
    assert_eq(pub_color, rt_pal.ink, "publisher line uses high-contrast pal.ink")
    assert_eq(isbn_color, rt_pal.ink, "isbn line uses high-contrast pal.ink")
    assert_eq(time_color, rt_pal.ink, "reading time line uses high-contrast pal.ink")

    screen_w, screen_h = orig_w, orig_h
    package.loaded["device"].screen.scaleBySize = orig_scale
end

-- Circular avatar corner masking prevents diagonal square bleed
do
    local pal = Theme.palette()
    local av_bb = makeFakeBB()
    local img_mod = package.loaded["ui/widget/imagewidget"]
    local orig_new = img_mod.new
    img_mod.new = function(_self, opts)
        return {
            _opts = opts,
            paintTo = function() end,
        }
    end
    Canvas.clearCache()
    Canvas.avatar(av_bb, "/tmp/test_avatar.jpg", "Pedro", 10, 20, 64, pal)
    img_mod.new = orig_new
    Canvas.clearCache()
    local top_left_masked, bottom_right_masked = false, false
    for _i, op in ipairs(av_bb._ops) do
        if op.op == "rect" and op.color == pal.bg and op.h == 1 then
            if op.x == 10 and op.y == 20 and op.w > 10 then
                top_left_masked = true
            end
            if op.y == 83 and op.x + op.w == 74 and op.w > 10 then
                bottom_right_masked = true
            end
        end
    end
    assert_eq(top_left_masked, true, "avatar masks top-left square corner with background")
    assert_eq(bottom_right_masked, true, "avatar masks bottom-right square corner with background")
end

-- Enriched Profile & Goal: ratings/reviews counts, top 3 genres, and crisp e-ink contrast
do
    local SkoobHub = require("skoob_hub")
    local orig_w, orig_h = screen_w, screen_h
    local orig_scale = package.loaded["device"].screen.scaleBySize
    screen_w, screen_h = 600, 800
    package.loaded["device"].screen.scaleBySize = function(_self, v) return v end

    local prof_bb = makeFakeBB()
    local pal = Theme.palette()
    local prof_hub = SkoobHub:new({
        connected = true,
        active_tab = "profile",
        user = { name = "Pedro Machado", username = "Pedro", bio = "Skoob-doo-bee-doo" },
        stats = {
            year = 2026,
            goal_pct = 100,
            goal_books = "Lidos 3 de 3",
            goal_read_pages = "992 páginas",
            goal_total_pages = "992 páginas",
            goal_current_pace = "Atual: 3 págs/dia",
            goal_ideal_pace = "Ideal: 0 págs/dia",
            pages_read = "1.216",
            streak = "3",
            average_rating = "5",
            ratings_count = 14,
            reviews_count = 4,
            reading_rhythm = "4 páginas por dia • 1256 lidos na meta",
            month_reads = {
                { title = "Jan", count = 1 },
                { title = "Fev", count = 0 },
                { title = "Mar", count = 2 },
            },
            most_read_genres = {
                { title = "Ficção científica", count = 5, percentage = 50 },
                { title = "Fantasia", count = 3, percentage = 30 },
                { title = "Romance", count = 2, percentage = 20 },
            },
        },
    })
    prof_hub:paintTo(prof_bb, 0, 0)
    local p_texts = {}
    local username_is_ink = false
    local active_month_is_ink = false
    for _i, op in ipairs(prof_bb._ops) do
        if op.op == "text" and op.text ~= nil then
            local t = tostring(op.text)
            p_texts[#p_texts + 1] = t
            if t == "@Pedro" and op.color == pal.ink then username_is_ink = true end
            if t == "Jan" and op.color == pal.ink then active_month_is_ink = true end
        end
    end
    local p_joined = table.concat(p_texts, "\n")
    assert_eq(username_is_ink, true, "profile username uses high-contrast ink color")
    assert_eq(active_month_is_ink, true, "active month label uses high-contrast ink color")
    assert_eq(p_joined:find("Avaliações", 1, true) ~= nil, true, "profile shows ratings count label")
    assert_eq(p_joined:find("14", 1, true) ~= nil, true, "profile shows ratings count value")
    assert_eq(p_joined:find("Resenhas", 1, true) ~= nil, true, "profile shows reviews count label")
    assert_eq(p_joined:find("Gêneros mais lidos", 1, true) ~= nil, true, "profile shows top genres section")
    assert_eq(p_joined:find("Ficção científica", 1, true) ~= nil, true, "profile renders top genre #1")
    assert_eq(prof_hub.max_scroll > 0, true, "profile enables scrolling when genres extend past viewport")
    local prof_bb2 = makeFakeBB()
    prof_hub:scrollToEnd()
    prof_hub:paintTo(prof_bb2, 0, 0)
    local p_texts2 = {}
    for _i, op in ipairs(prof_bb2._ops) do
        if op.op == "text" and op.text ~= nil then
            p_texts2[#p_texts2 + 1] = tostring(op.text)
        end
    end
    local p_joined2 = table.concat(p_texts2, "\n")
    assert_eq(p_joined2:find("Fantasia", 1, true) ~= nil, true, "profile renders top genre #2 after scrolling")
    assert_eq(p_joined2:find("Romance", 1, true) ~= nil, true, "profile renders top genre #3 after scrolling")

    -- refreshStats parses ratings, reviews, and top 3 most_read_genres from Skoob 5.7.1 StatisticsResponse
    local SkoobMod = require("main")
    local rs_settings = makeMemSettings()
    rs_settings:setTokens(VALID_JWT, VALID_JWT, "1")
    local s_inst = setmetatable({
        settings = rs_settings,
        isOnline = function() return true end,
        api = {
            getStatistics = function()
                return {
                    current_year = 2026,
                    pagemeter = { value = "1.216" },
                    daily_streak = { value = "3" },
                    average_rating = { value = "5" },
                    ratings = { first_value = 14, first_description = "avaliações" },
                    reviews = { first_value = 4, first_description = "resenhas" },
                    most_read_genres = {
                        title = "Gêneros",
                        items = {
                            { title = "Ficção", count = 5, percentage = 50 },
                            { title = "Fantasia", count = 3, percentage = 30 },
                            { title = "Terror", count = 2, percentage = 20 },
                            { title = "Biografia", count = 1, percentage = 10 },
                        },
                    },
                }
            end,
            getReadingGoal = function() return nil end,
        },
    }, { __index = SkoobMod })
    local cached = s_inst:refreshStats(true)
    assert_eq(cached.ratings_count, 14, "refreshStats stores ratings_count")
    assert_eq(cached.reviews_count, 4, "refreshStats stores reviews_count")
    assert_eq(type(cached.most_read_genres) == "table" and #cached.most_read_genres, 3, "refreshStats keeps top 3 genres")
    assert_eq(cached.most_read_genres[1].title, "Ficção", "refreshStats keeps genre title")

    screen_w, screen_h = orig_w, orig_h
    package.loaded["device"].screen.scaleBySize = orig_scale
end
end)()

-- Skoob metadata reuse (sidecar custom_metadata.lua + custom cover + backup/restore)
;(function()
    local Metadata = require("skoob_metadata")

    -- formatTitle
    assert_eq(Metadata.formatTitle("Duna", "Edição de Luxo"), "Duna: Edição de Luxo", "formatTitle appends subtitle")
    assert_eq(Metadata.formatTitle("Duna", ""), "Duna", "formatTitle ignores empty subtitle")
    assert_eq(Metadata.formatTitle("Duna: Edição de Luxo", "edição de luxo"), "Duna: Edição de Luxo", "formatTitle avoids duplicate subtitle case-insensitively")
    assert_eq(Metadata.formatTitle("Duna", "Duna"), "Duna", "formatTitle avoids identical subtitle")

    -- buildCustomProps
    local props, count = Metadata.buildCustomProps(
        { edition_id = 1, title = "Fallback", author = "Fallback Author", year = 2000 },
        {
            title = "O Hobbit",
            subtitle = "Lá e de Volta Outra Vez",
            author = "J. R. R. Tolkien",
            publisher = "HarperCollins",
            year = 2019,
            isbn13 = "9788595084742",
            language = "pt-BR",
            genres = { { name = "Fantasia" }, "Aventura" },
            about = { description = "<p>Uma grande <b>aventura</b>.</p>" },
        },
        {}
    )
    assert_eq(count > 0, true, "buildCustomProps counts fields")
    assert_eq(props.title, "O Hobbit: Lá e de Volta Outra Vez", "buildCustomProps formats title with subtitle")
    assert_eq(props.authors, "J. R. R. Tolkien", "buildCustomProps sets authors")
    assert_eq(props.publisher, "HarperCollins", "buildCustomProps sets publisher")
    assert_eq(props.year, "2019", "buildCustomProps sets year string")
    assert_eq(props.identifiers, "9788595084742", "buildCustomProps sets identifiers from isbn13")
    assert_eq(props.language, "pt-BR", "buildCustomProps sets language")
    assert_eq(props.keywords, "Fantasia\nAventura", "buildCustomProps joins genres into keywords with newlines for KOReader")
    assert_eq(props.description:find("Uma grande aventura.", 1, true) ~= nil, true, "buildCustomProps strips html from synopsis")
    assert_eq(props.description:find("HarperCollins", 1, true) ~= nil, true, "buildCustomProps appends publisher footer")
    assert_eq(props.description:find("2019", 1, true) ~= nil, true, "buildCustomProps appends year footer")
    assert_eq(props.description:find("9788595084742", 1, true) ~= nil, true, "buildCustomProps appends isbn footer")

    local minimal_props, minimal_count = Metadata.buildCustomProps({ title = "Só Título" }, nil, nil)
    assert_eq(minimal_props.title, "Só Título", "buildCustomProps uses book fallback title")
    assert_eq(minimal_props.authors, nil, "buildCustomProps omits empty authors")
    assert_eq(minimal_props.description, nil, "buildCustomProps omits empty description")
    assert_eq(minimal_count, 1, "buildCustomProps counts only non-empty fields")

    -- In-memory FS + fake DocSettings for apply/restore lifecycle
    local function makeFakeEnv(initial_files)
        local files = {}
        for k, v in pairs(initial_files or {}) do
            files[k] = v
        end
        local flushed_custom = {}
        local invalidated = {}
        local saved_settings_store = {}

        local function copyValue(v)
            if type(v) ~= "table" then return v end
            local out = {}
            for k, item in pairs(v) do out[k] = copyValue(item) end
            return out
        end

        local deps = {
            ensure_dir = function() return true end,
            file_exists = function(p) return files[p] ~= nil and #files[p] > 0 end,
            read_file = function(p) return files[p] end,
            write_file = function(p, data) files[p] = data; return true end,
            remove_file = function(p) files[p] = nil; return true end,
            doc_settings_mod = {
                getSidecarDir = function(_self, doc_path)
                    return doc_path:gsub("%.[^%.]+$", "") .. ".sdr"
                end,
                findCustomMetadataFile = function(_self, doc_path)
                    local p = doc_path:gsub("%.[^%.]+$", "") .. ".sdr/custom_metadata.lua"
                    return files[p] and p or nil
                end,
                findCustomCoverFile = function(_self, doc_path)
                    local base = doc_path:gsub("%.[^%.]+$", "") .. ".sdr/"
                    for _, ext in ipairs({ "jpg", "png", "jpeg" }) do
                        local p = base .. "cover." .. ext
                        if files[p] then return p end
                    end
                    return nil
                end,
                openSettingsFile = function(path)
                    local data = copyValue(saved_settings_store[path] or {})
                    return {
                        data = data,
                        sidecar_file = path,
                        readSetting = function(self, k) return self.data[k] end,
                        saveSetting = function(self, k, v) self.data[k] = copyValue(v) end,
                        flushCustomMetadata = function(self, _doc_path)
                            saved_settings_store[path] = copyValue(self.data)
                            files[path] = "CUSTOM_META"
                            flushed_custom[#flushed_custom + 1] = { path = path, data = copyValue(self.data) }
                            return true
                        end,
                    }
                end,
            },
            book_info_manager = {
                deleteBookInfo = function(_self, doc_path)
                    invalidated[#invalidated + 1] = doc_path
                end,
            },
            backup_dir = "/tmp/meta_backups",
        }
        return deps, files, saved_settings_store, flushed_custom, invalidated
    end

    -- Case 1: no prior custom metadata or cover -> apply creates them, restore removes them
    local deps1, files1, store1, _flushed1, inv1 = makeFakeEnv({ ["/skoob_cache/10.jpg"] = "SKOOB_COVER_10" })
    local ui1 = {
        document = {
            file = "/books/duna.epub",
            getProps = function() return { title = "Old", authors = "Old Author" } end,
        },
        doc_props = { title = "Old", authors = "Old Author" },
    }
    local res1 = Metadata.apply({
        doc_path = "/books/duna.epub",
        digest = "dg1",
        book = { edition_id = 10, title = "Duna", author = "Frank Herbert" },
        details = { title = "Duna", author = "Frank Herbert", description = "Arrakis." },
        options = {},
        cover_src = "/skoob_cache/10.jpg",
        ui = ui1,
        deps = deps1,
    })
    assert_eq(res1.ok, true, "apply succeeds without prior metadata")
    assert_eq(res1.cover_applied, true, "apply copies cover")
    assert_eq(res1.cover_pending, false, "apply marks cover not pending")
    assert_eq(files1["/books/duna.sdr/cover.jpg"], "SKOOB_COVER_10", "apply writes cover.jpg to sidecar")
    assert_eq(store1["/books/duna.sdr/custom_metadata.lua"].custom_props.title, "Duna", "apply writes custom_props.title")
    assert_eq(ui1.doc_props.title, "Duna", "apply updates open ui.doc_props.title")
    assert_eq(#inv1, 1, "apply invalidates BookInfoManager cache")

    local restore1 = Metadata.restore({
        doc_path = "/books/duna.epub",
        digest = "dg1",
        backup = res1.backup,
        ui = ui1,
        deps = deps1,
    })
    assert_eq(restore1.ok, true, "restore succeeds")
    assert_eq(restore1.restored_previous, false, "restore reports clean removal when no prior metadata")
    assert_eq(files1["/books/duna.sdr/custom_metadata.lua"], nil, "restore removes custom_metadata.lua")
    assert_eq(files1["/books/duna.sdr/cover.jpg"], nil, "restore removes cover.jpg")
    assert_eq(#inv1, 2, "restore invalidates BookInfoManager cache")

    -- Case 2: existing custom metadata and custom cover -> backup once, re-apply keeps original backup, restore restores exact previous state
    local deps2, files2, store2 = makeFakeEnv({
        ["/books/neuromancer.sdr/custom_metadata.lua"] = "OLD_META",
        ["/books/neuromancer.sdr/cover.png"] = "USER_CUSTOM_COVER",
        ["/skoob_cache/20.jpg"] = "SKOOB_COVER_20",
        ["/skoob_cache/21.jpg"] = "SKOOB_COVER_21",
    })
    store2["/books/neuromancer.sdr/custom_metadata.lua"] = { custom_props = { title = "Meu Título", authors = "Meu Autor" } }
    local ui2 = { document = { file = "/books/neuromancer.epub" }, doc_props = { title = "Meu Título" } }
    local first_apply = Metadata.apply({
        doc_path = "/books/neuromancer.epub",
        digest = "dg2",
        book = { edition_id = 20, title = "Neuromancer", author = "William Gibson" },
        details = { title = "Neuromancer", author = "William Gibson" },
        cover_src = "/skoob_cache/20.jpg",
        ui = ui2,
        deps = deps2,
    })
    assert_eq(first_apply.ok, true, "first apply with prior metadata succeeds")
    assert_eq(first_apply.backup.had_custom_metadata, true, "backup records had_custom_metadata")
    assert_eq(first_apply.backup.custom_props.title, "Meu Título", "backup keeps previous custom_props")
    assert_eq(first_apply.backup.had_custom_cover, true, "backup records had_custom_cover")
    assert_eq(files2[first_apply.backup.cover_backup_path], "USER_CUSTOM_COVER", "backup copies previous cover bytes")
    assert_eq(files2["/books/neuromancer.sdr/cover.png"], nil, "apply removes conflicting old cover.png after backing up")
    assert_eq(files2["/books/neuromancer.sdr/cover.jpg"], "SKOOB_COVER_20", "apply writes new cover.jpg")

    local second_apply = Metadata.apply({
        doc_path = "/books/neuromancer.epub",
        digest = "dg2",
        existing_backup = first_apply.backup,
        book = { edition_id = 21, title = "Neuromancer 2", author = "William Gibson" },
        details = { title = "Neuromancer 2", author = "William Gibson" },
        cover_src = "/skoob_cache/21.jpg",
        ui = ui2,
        deps = deps2,
    })
    assert_eq(second_apply.backup.custom_props.title, "Meu Título", "re-apply preserves original backup")

    local restore2 = Metadata.restore({
        doc_path = "/books/neuromancer.epub",
        digest = "dg2",
        backup = second_apply.backup,
        ui = ui2,
        deps = deps2,
    })
    assert_eq(restore2.ok, true, "restore with prior backup succeeds")
    assert_eq(restore2.restored_previous, true, "restore reports previous metadata restored")
    assert_eq(store2["/books/neuromancer.sdr/custom_metadata.lua"].custom_props.title, "Meu Título", "restore writes back original custom_props")
    assert_eq(files2["/books/neuromancer.sdr/cover.jpg"], nil, "restore removes Skoob cover.jpg")
    assert_eq(files2["/books/neuromancer.sdr/cover.png"], "USER_CUSTOM_COVER", "restore puts back original cover.png")
    assert_eq(files2[first_apply.backup.cover_backup_path], nil, "restore deletes backup cover file")

    -- Case 3: offline / missing cover -> text still applied, cover_pending = true
    local deps3, files3, store3 = makeFakeEnv({})
    local res3 = Metadata.apply({
        doc_path = "/books/offline.epub",
        digest = "dg3",
        book = { edition_id = 30, title = "Livro Offline", author = "Autor" },
        details = nil,
        cover_src = nil,
        cover_expected = true,
        deps = deps3,
    })
    assert_eq(res3.ok, true, "offline apply still succeeds for text")
    assert_eq(res3.cover_applied, false, "offline apply sets cover_applied=false")
    assert_eq(res3.cover_pending, true, "offline apply sets cover_pending=true")
    assert_eq(store3["/books/offline.sdr/custom_metadata.lua"].custom_props.title, "Livro Offline", "offline apply saves text metadata")
    assert_eq(files3["/books/offline.sdr/cover.jpg"], nil, "offline apply does not write empty cover")

    -- Settings: metadataSyncMode
    local ms = makeMemSettings()
    assert_eq(ms:metadataSyncMode(), "ask", "metadataSyncMode defaults to ask")
    ms:setMetadataSyncMode("always")
    assert_eq(ms:metadataSyncMode(), "always", "metadataSyncMode stores always")
    ms:setMetadataSyncMode("invalid")
    assert_eq(ms:metadataSyncMode(), "always", "metadataSyncMode ignores invalid value")
    ms:setMetadataSyncMode("never")
    assert_eq(ms:metadataSyncMode(), "never", "metadataSyncMode stores never")

    -- main.lua integration: linkBook respects metadata_sync_mode (never / ask / always)
    local SkoobMod = require("main")
    local prompted = 0
    local applied_auto = 0
    local function makeMainStub(mode)
        local s = makeMemSettings()
        s:setTokens(VALID_JWT, VALID_JWT, "1")
        s:setMetadataSyncMode(mode)
        return setmetatable({
            settings = s,
            digest = "md5_test",
            isOnline = function() return false end,
            scheduleIntervalSync = function() end,
            notify = function() end,
            promptMetadataOnLink = function() prompted = prompted + 1 end,
            applyBookMetadata = function() applied_auto = applied_auto + 1 end,
            api = {},
            covers = { cachedPath = function() return nil end },
        }, { __index = SkoobMod })
    end

    makeMainStub("never"):linkBook({ edition_id = 1, title = "A" })
    assert_eq(prompted, 0, "linkBook never does not prompt")
    assert_eq(applied_auto, 0, "linkBook never does not auto-apply")

    makeMainStub("ask"):linkBook({ edition_id = 2, title = "B" })
    assert_eq(prompted, 1, "linkBook ask opens prompt")
    assert_eq(applied_auto, 0, "linkBook ask does not auto-apply immediately")

    makeMainStub("always"):linkBook({ edition_id = 3, title = "C" })
    assert_eq(applied_auto, 1, "linkBook always applies metadata automatically")

    -- Re-linking preserves existing metadata backup/applied flags
    local relink_stub = makeMainStub("never")
    relink_stub.settings:setLink("md5_test", {
        edition_id = 10,
        title = "Old Ed",
        metadata_applied = true,
        metadata_cover_applied = true,
        metadata_backup = { had_custom_metadata = false },
        metadata_edition_id = 10,
    })
    relink_stub:linkBook({ edition_id = 20, title = "New Ed" }, { confirmed_replace = true })
    local relinked = relink_stub.settings:getLink("md5_test")
    assert_eq(relinked.edition_id, 20, "relink updates edition_id")
    assert_eq(relinked.metadata_applied, true, "relink preserves metadata_applied")
    assert_eq(type(relinked.metadata_backup) == "table", true, "relink preserves metadata_backup")
    assert_eq(relinked.metadata_edition_id, 10, "relink preserves metadata_edition_id")

    -- display_title synced in open ui.doc_props on apply and restore
    assert_eq(ui1.doc_props.title, "Old", "restore resets ui1.doc_props.title from document:getProps()")
    assert_eq(ui1.doc_props.display_title, "Old", "restore resets ui1.doc_props.display_title from document:getProps()")
    local ui_dt = { document = { file = "/books/dt.epub" }, doc_props = { title = "Old", display_title = "Old" } }
    local deps_dt = makeFakeEnv({ ["/skoob_cache/dt.jpg"] = "IMG" })
    Metadata.apply({
        doc_path = "/books/dt.epub",
        digest = "dg_dt",
        book = { edition_id = 99, title = "Novo Título" },
        cover_src = "/skoob_cache/dt.jpg",
        ui = ui_dt,
        deps = deps_dt,
    })
    assert_eq(ui_dt.doc_props.display_title, "Novo Título", "apply updates ui.doc_props.display_title")

    -- buildSettingsRows includes metadata_sync_mode cycling ask -> always -> never -> ask
    local rows_stub = makeMainStub("ask")
    local rows = rows_stub:buildSettingsRows()
    local meta_row = nil
    for _i, r in ipairs(rows) do
        if r.key == "metadata_sync_mode" then meta_row = r end
    end
    assert_eq(meta_row ~= nil, true, "settings includes metadata_sync_mode row")
    meta_row.on_tap()
    assert_eq(rows_stub.settings:metadataSyncMode(), "always", "metadata_sync_mode cycles ask -> always")
    rows = rows_stub:buildSettingsRows()
    for _i, r in ipairs(rows) do
        if r.key == "metadata_sync_mode" then meta_row = r end
    end
    meta_row.on_tap()
    assert_eq(rows_stub.settings:metadataSyncMode(), "never", "metadata_sync_mode cycles always -> never")
    rows = rows_stub:buildSettingsRows()
    for _i, r in ipairs(rows) do
        if r.key == "metadata_sync_mode" then meta_row = r end
    end
    meta_row.on_tap()
    assert_eq(rows_stub.settings:metadataSyncMode(), "ask", "metadata_sync_mode cycles never -> ask")

    -- Book Detail page shows Update metadata and Restore originals buttons when linked/applied
    local SkoobHub = require("skoob_hub")
    local detail_applied_called = 0
    local detail_restored_called = 0
    local d_hub = SkoobHub:new({
        connected = true,
        page_stack = {
            {
                name = "book_detail",
                data = {
                    book = { edition_id = 77, title = "Duna", author = "Frank Herbert" },
                    details = { edition_id = 77, title = "Duna", author = "Frank Herbert" },
                    is_linked = true,
                    can_link = false,
                    can_manage_metadata = true,
                    metadata_applied = true,
                    history = {},
                },
            },
        },
        on_detail_sync = function() end,
        on_detail_apply_metadata = function() detail_applied_called = detail_applied_called + 1 end,
        on_detail_restore_metadata = function() detail_restored_called = detail_restored_called + 1 end,
    })
    d_hub:init()
    local d_bb = makeFakeBB()
    d_hub:paintTo(d_bb, 0, 0)
    local d_texts = {}
    for _i, op in ipairs(d_bb._ops) do
        if op.op == "text" and op.text ~= nil then d_texts[#d_texts + 1] = tostring(op.text) end
    end
    local d_joined = table.concat(d_texts, "\n")
    assert_eq(d_joined:find("Atualizar metadados", 1, true) ~= nil, true, "detail shows Atualizar metadados when linked")
    assert_eq(d_joined:find("Restaurar originais", 1, true) ~= nil, true, "detail shows Restaurar originais when metadata applied")

    local found_apply, found_restore = false, false
    for _i, hb in ipairs(d_hub.hitboxes or {}) do
        if hb.id == "detail:apply_metadata" then
            found_apply = true
            hb.callback()
        elseif hb.id == "detail:restore_metadata" then
            found_restore = true
            hb.callback()
        end
    end
    assert_eq(found_apply, true, "detail registers detail:apply_metadata hitbox")
    assert_eq(found_restore, true, "detail registers detail:restore_metadata hitbox")
    assert_eq(detail_applied_called, 1, "detail:apply_metadata invokes callback")
    assert_eq(detail_restored_called, 1, "detail:restore_metadata invokes callback")

    -- 1. Book Detail shows Update metadata for already-linked book even when opened from shelf (is_linked=false, can_manage_metadata=true)
    local shelf_meta_called = 0
    local sd_hub = SkoobHub:new({
        connected = true,
        page_stack = {
            {
                name = "book_detail",
                data = {
                    book = { edition_id = 88, title = "1984", author = "George Orwell" },
                    details = { edition_id = 88, title = "1984", author = "George Orwell" },
                    is_linked = false,
                    can_link = false,
                    can_manage_metadata = true,
                    metadata_applied = false,
                    history = {},
                },
            },
        },
        on_detail_apply_metadata = function() shelf_meta_called = shelf_meta_called + 1 end,
    })
    sd_hub:init()
    local sd_bb = makeFakeBB()
    sd_hub:paintTo(sd_bb, 0, 0)
    local sd_texts = {}
    for _i, op in ipairs(sd_bb._ops) do
        if op.op == "text" and op.text ~= nil then sd_texts[#sd_texts + 1] = tostring(op.text) end
    end
    assert_eq(table.concat(sd_texts, "\n"):find("Atualizar metadados", 1, true) ~= nil, true, "detail shows Atualizar metadados from shelf when can_manage_metadata=true")
    local sd_found = false
    for _i, hb in ipairs(sd_hub.hitboxes or {}) do
        if hb.id == "detail:apply_metadata" then
            sd_found = true
            hb.callback()
        end
    end
    assert_eq(sd_found, true, "detail registers apply_metadata hitbox when can_manage_metadata=true")
    assert_eq(shelf_meta_called, 1, "apply_metadata callback fires from shelf detail")

    -- 2. findLinkByEdition locates linked book across all links and linkBook stores doc_path
    local doc_stub = makeMainStub("never")
    doc_stub.documentPath = function() return "/books/1984.epub" end
    doc_stub:linkBook({ edition_id = 88, title = "1984" })
    assert_eq(doc_stub.settings:getLink("md5_test").doc_path, "/books/1984.epub", "linkBook persists doc_path")
    doc_stub.digest = nil
    local found_dg, found_lnk = doc_stub:findLinkByEdition(88)
    assert_eq(found_dg, "md5_test", "findLinkByEdition finds digest outside reader")
    assert_eq(found_lnk.doc_path, "/books/1984.epub", "findLinkByEdition returns stored doc_path")

    -- 3. Popup Sync button defaults to white (active=false) and turns black (active=true) only when clicked
    local SkoobPopup = require("skoob_popup")
    local orig_force_repaint = package.loaded["ui/uimanager"].forceRePaint
    local seen_sync_active_before = nil
    local seen_sync_active_during = nil
    local sync_cb_called = 0
    local popup = SkoobPopup:new({
        connected = true,
        link = { edition_id = 88, title = "1984", author = "George Orwell", status = "reading" },
        on_sync = function() sync_cb_called = sync_cb_called + 1 end,
    })
    popup:init()
    local Canvas = require("skoob_canvas")
    local orig_circle = Canvas.circleButton
    local captured_active = {}
    Canvas.circleButton = function(bb, cx, cy, r, opts)
        captured_active[opts.icon] = opts.active
        return orig_circle(bb, cx, cy, r, opts)
    end
    popup:paintTo(makeFakeBB(), 0, 0)
    seen_sync_active_before = captured_active["sync"]
    package.loaded["ui/uimanager"].forceRePaint = function()
        captured_active = {}
        popup:paintTo(makeFakeBB(), 0, 0)
        seen_sync_active_during = captured_active["sync"]
    end
    for _i, hb in ipairs(popup.hitboxes or {}) do
        if hb.id == "sync" then
            hb.callback()
            break
        end
    end
    Canvas.circleButton = orig_circle
    package.loaded["ui/uimanager"].forceRePaint = orig_force_repaint
    assert_eq(seen_sync_active_before, false, "popup sync button defaults to white (active=false)")
    assert_eq(seen_sync_active_during, true, "popup sync button turns black (active=true) while syncing")
    assert_eq(sync_cb_called, 1, "popup sync button invokes on_sync")

    -- Popup sync footer ("Synced today at..." / "Not synced yet") uses high-contrast pal.ink
    local foot_bb = makeFakeBB()
    local foot_popup = SkoobPopup:new({
        connected = true,
        link = { edition_id = 88, title = "1984", author = "George Orwell", status = "reading", synced_at = os.time() },
    })
    foot_popup:init()
    foot_popup:paintTo(foot_bb, 0, 0)
    local foot_color = nil
    for _i, op in ipairs(foot_bb._ops) do
        if op.op == "text" and op.text ~= nil and tostring(op.text):find("Sincronizado", 1, true) then
            foot_color = op.color
        end
    end
    assert_eq(foot_color, Theme.palette().ink, "popup sync footer uses high-contrast pal.ink")

    -- 4. Sync moves want_to_read -> reading automatically and retries HTTP 404
    local wtr_settings = makeMemSettings()
    wtr_settings:setLink("wtr1", { edition_id = 500, title = "Livro Quero Ler", pages = 200, status = "want_to_read" })
    local calls_wtr = {}
    local wtr_sync = Sync:new({
        setBookStatus = function(_self, ed, st)
            calls_wtr[#calls_wtr + 1] = "status:" .. tostring(ed) .. ":" .. tostring(st)
            return { ok = true }, 200
        end,
        postHistory = function(_self, ed, ptype, pval)
            calls_wtr[#calls_wtr + 1] = "history:" .. tostring(ed) .. ":" .. tostring(ptype) .. ":" .. tostring(pval)
            return { ok = true }, 200
        end,
    }, wtr_settings, function() return 1000 end, function() return "2026-12-23" end)
    local wtr_res = wtr_sync:pushProgress("wtr1", 0.1, { force = true })
    assert_eq(wtr_res.state, "sent", "want_to_read book syncs after promoting to reading")
    assert_eq(wtr_res.moved_to_reading, true, "want_to_read result reports moved_to_reading")
    assert_eq(calls_wtr[1], "status:500:reading", "setBookStatus(reading) called before postHistory")
    assert_eq(calls_wtr[2], "history:500:pages:20", "postHistory called after promoting to reading")
    assert_eq(wtr_settings:getLink("wtr1").status, "reading", "link status updated to reading")

    local r404_settings = makeMemSettings()
    r404_settings:setLink("r404", { edition_id = 501, title = "Livro 404", pages = 100, status = nil })
    local r404_attempts = 0
    local r404_status_calls = 0
    local r404_sync = Sync:new({
        setBookStatus = function(_self, _ed, st)
            if st == "reading" then
                r404_status_calls = r404_status_calls + 1
                return { ok = true }, 200
            end
            return nil, 400
        end,
        postHistory = function(_self)
            r404_attempts = r404_attempts + 1
            if r404_attempts == 1 then
                return nil, 404, "not_found"
            end
            return { ok = true }, 200
        end,
    }, r404_settings, function() return 1000 end, function() return "2026-12-23" end)
    local r404_res = r404_sync:pushProgress("r404", 0.25, { force = true })
    assert_eq(r404_res.state, "sent", "404 retries after promoting to reading")
    assert_eq(r404_res.moved_to_reading, true, "404 retry reports moved_to_reading")
    assert_eq(r404_status_calls, 1, "404 triggers single setBookStatus(reading)")
    assert_eq(r404_attempts, 2, "404 retries postHistory once")

    -- 5. syncCurrentBook with defer_notify returns message instead of showing InfoMessage before popup reopens
    local dn_notified = 0
    local dn_stub = makeMainStub("never")
    dn_stub.settings:setLink("md5_test", { edition_id = 502, title = "Livro", pages = 100, status = "reading" })
    dn_stub.isOnline = function() return true end
    dn_stub.currentPercent = function() return 0.5 end
    dn_stub.notify = function() dn_notified = dn_notified + 1 end
    dn_stub.sync = {
        flushOutbox = function() return { sent = 0 } end,
        pushProgress = function() return { state = "rejected", status = 404 } end,
    }
    local dn_res = dn_stub:syncCurrentBook({ force = true, defer_notify = true })
    assert_eq(dn_notified, 0, "defer_notify suppresses immediate InfoMessage")
    assert_eq(type(dn_res._notify_text) == "string" and dn_res._notify_text:find("404", 1, true) ~= nil, true, "defer_notify returns error message text")

    -- 6. syncCurrentBook early exits also respect defer_notify
    local early_notified = 0
    local early_stub = makeMainStub("never")
    early_stub.settings:setLink("md5_test", { edition_id = 502, title = "Livro", pages = 100 })
    early_stub.currentPercent = function() return nil end
    early_stub.notify = function() early_notified = early_notified + 1 end
    local early_res = early_stub:syncCurrentBook({ force = true, defer_notify = true })
    assert_eq(early_notified, 0, "early exit respects defer_notify")
    assert_eq(type(early_res._notify_text) == "string" and #early_res._notify_text > 0, true, "early exit returns _notify_text")

    -- 7. InvalidateMetadataCache broadcast + doc_settings cache reset + clearing injected ui.doc_props on restore
    local broadcasted = {}
    local ds_resets = 0
    local deps_ev, files_ev = makeFakeEnv({ ["/skoob_cache/70.jpg"] = "COVER70" })
    deps_ev.ui_manager = {
        broadcastEvent = function(_self, ev) broadcasted[#broadcasted + 1] = ev end,
    }
    deps_ev.event_cls = {
        new = function(_self, name, arg) return { name = name, arg = arg } end,
    }
    local ui_ev = {
        document = {
            file = "/books/ev.epub",
            getProps = function() return { title = "Original EPUB" } end,
        },
        doc_props = { title = "Original EPUB", display_title = "Original EPUB" },
        doc_settings = {
            getCustomCoverFile = function(_self, force) if force then ds_resets = ds_resets + 1 end end,
            getCustomMetadataFile = function(_self, force) if force then ds_resets = ds_resets + 1 end end,
        },
    }
    local ev_apply = Metadata.apply({
        doc_path = "/books/ev.epub",
        digest = "dg_ev",
        book = { edition_id = 70, title = "Skoob Title" },
        details = { title = "Skoob Title", publisher = "Ed", year = 2024, description = "Sinopse", genres = { "Sci-Fi" } },
        cover_src = "/skoob_cache/70.jpg",
        ui = ui_ev,
        deps = deps_ev,
    })
    assert_eq(ev_apply.ok, true, "apply with event broadcast succeeds")
    assert_eq(#broadcasted, 2, "apply broadcasts InvalidateMetadataCache and BookMetadataChanged")
    assert_eq(broadcasted[1].name, "InvalidateMetadataCache", "event name is InvalidateMetadataCache")
    assert_eq(broadcasted[2].name, "BookMetadataChanged", "event name is BookMetadataChanged")
    assert_eq(broadcasted[1].arg, "/books/ev.epub", "event carries doc_path")
    assert_eq(ds_resets, 2, "apply resets doc_settings custom cover & metadata caches")
    assert_eq(ui_ev.doc_props.description ~= nil, true, "apply sets description on ui.doc_props")
    assert_eq(ui_ev.doc_props.keywords, "Sci-Fi", "apply sets keywords on ui.doc_props")

    local ev_restore = Metadata.restore({
        doc_path = "/books/ev.epub",
        digest = "dg_ev",
        backup = ev_apply.backup,
        ui = ui_ev,
        deps = deps_ev,
    })
    assert_eq(ev_restore.ok, true, "restore succeeds")
    assert_eq(ui_ev.doc_props.title, "Original EPUB", "restore restores original title")
    assert_eq(ui_ev.doc_props.description, nil, "restore clears Skoob-injected description from ui.doc_props")
    assert_eq(ui_ev.doc_props.keywords, nil, "restore clears Skoob-injected keywords from ui.doc_props")
    assert_eq(ui_ev.doc_props.publisher, nil, "restore clears Skoob-injected publisher from ui.doc_props")
    assert_eq(#broadcasted, 4, "restore broadcasts InvalidateMetadataCache and BookMetadataChanged")

    -- 8. flushCustomMetadata returning nil/false is treated as failure, and alternate candidate dir is removed on restore
    local deps_fail, _files_fail = makeFakeEnv({})
    deps_fail.doc_settings_mod.openSettingsFile = function(path)
        return {
            data = {},
            sidecar_file = path,
            saveSetting = function(self, k, v) self.data[k] = v end,
            flushCustomMetadata = function() return nil end,
        }
    end
    local fail_res = Metadata.apply({
        doc_path = "/books/fail.epub",
        digest = "dg_fail",
        book = { edition_id = 71, title = "Fail" },
        deps = deps_fail,
    })
    assert_eq(fail_res.ok, false, "apply fails when flushCustomMetadata returns nil")
    assert_eq(fail_res.reason, "flush_failed", "apply reports flush_failed reason")

    local deps_alt, files_alt = makeFakeEnv({})
    local alt_path = "/hash_dir/abc/custom_metadata.lua"
    deps_alt.doc_settings_mod.findCustomMetadataFile = function() return files_alt[alt_path] and alt_path or nil end
    deps_alt.doc_settings_mod.openSettingsFile = function(path)
        return {
            data = {},
            sidecar_file = path,
            saveSetting = function(self, k, v) self.data[k] = v end,
            flushCustomMetadata = function() files_alt[alt_path] = "ALT"; return true end,
        }
    end
    local alt_apply = Metadata.apply({
        doc_path = "/books/alt.epub",
        digest = "dg_alt",
        book = { edition_id = 72, title = "Alt" },
        deps = deps_alt,
    })
    assert_eq(alt_apply.ok, true, "apply succeeds with alternate custom_metadata path")
    assert_eq(alt_apply.backup.applied_metadata_path, alt_path, "backup records actual written custom_metadata path")
    Metadata.restore({ doc_path = "/books/alt.epub", digest = "dg_alt", backup = alt_apply.backup, deps = deps_alt })
    assert_eq(files_alt[alt_path], nil, "restore removes actual written custom_metadata path in alternate dir")

    -- 9. Cover safety: abort if existing cover cannot be backed up; keep old cover if new cover write fails; fail restore if backup cover unreadable
    local deps_nb, files_nb = makeFakeEnv({
        ["/books/nb.sdr/cover.png"] = "EXISTING_USER_COVER",
        ["/skoob_cache/80.jpg"] = "NEW_COVER",
    })
    deps_nb.ensure_dir = function(p) return p ~= "/tmp/meta_backups" end
    local nb_res = Metadata.apply({
        doc_path = "/books/nb.epub",
        digest = "dg_nb",
        book = { edition_id = 80, title = "NB" },
        cover_src = "/skoob_cache/80.jpg",
        deps = deps_nb,
    })
    assert_eq(nb_res.ok, false, "apply aborts when existing cover cannot be backed up")
    assert_eq(nb_res.reason, "cover_backup_failed", "apply reports cover_backup_failed")
    assert_eq(files_nb["/books/nb.sdr/cover.png"], "EXISTING_USER_COVER", "existing cover untouched when backup fails")

    local deps_wf, files_wf = makeFakeEnv({
        ["/books/wf.sdr/cover.png"] = "KEEP_ME",
        ["/skoob_cache/81.jpg"] = "NEW_COVER",
    })
    local orig_wf_write = deps_wf.write_file
    deps_wf.write_file = function(p, data)
        if p:match("/cover%.jpg$") then return false end
        return orig_wf_write(p, data)
    end
    local wf_res = Metadata.apply({
        doc_path = "/books/wf.epub",
        digest = "dg_wf",
        book = { edition_id = 81, title = "WF" },
        cover_src = "/skoob_cache/81.jpg",
        deps = deps_wf,
    })
    assert_eq(wf_res.ok, true, "text metadata still applies when cover write fails")
    assert_eq(wf_res.cover_applied, false, "cover_applied is false when write fails")
    assert_eq(files_wf["/books/wf.sdr/cover.png"], "KEEP_ME", "existing cover is NOT deleted when new cover write fails")

    -- Missing backup cover causes restore to fail cleanly instead of reporting ok=true
    files_wf[wf_res.backup.cover_backup_path] = nil
    local wf_restore = Metadata.restore({
        doc_path = "/books/wf.epub",
        digest = "dg_wf",
        backup = wf_res.backup,
        deps = deps_wf,
    })
    assert_eq(wf_restore.ok, false, "restore fails if backed-up cover cannot be read")
    assert_eq(wf_restore.reason, "cover_restore_failed", "restore reports cover_restore_failed")

    -- 10. buildCustomProps handles empty strings/tables and year=0 cleanly
    local clean_props = Metadata.buildCustomProps(
        { title = "Book Title", author = "Book Author", publisher = "Book Pub", year = 2020, genres = { "Drama" } },
        { title = "", authors = {}, publisher = "", year = 0, genres = {} },
        { year = "0" }
    )
    assert_eq(clean_props.title, "Book Title", "empty details.title falls back to book.title")
    assert_eq(clean_props.authors, "Book Author", "empty details.authors falls back to book.author")
    assert_eq(clean_props.publisher, "Book Pub", "empty details.publisher falls back to book.publisher")
    assert_eq(clean_props.year, "2020", "year=0 falls back to valid book.year")
    assert_eq(clean_props.keywords, "Drama", "empty details.genres falls back to book.genres")
    local zero_year_props = Metadata.buildCustomProps({ title = "T", year = 0 }, nil, nil)
    assert_eq(zero_year_props.year, nil, "year=0 is omitted when no valid fallback exists")

    -- 11. Covers:clearFailed and force_retry unblock previously failed cover downloads
    local CoversMod = require("skoob_covers")
    local cov = CoversMod:new("/tmp/skoob_test_covers_retry")
    local p900 = cov:pathFor(900)
    cov.failed[p900] = true
    cov:clearFailed(900)
    assert_eq(cov.failed[p900], nil, "clearFailed(edition_id) clears specific failed entry")
    cov.failed[p900] = true
    cov:clearFailed()
    assert_eq(cov.failed[p900], nil, "clearFailed() clears all failed entries")

    -- 12. Sync:flushOutbox promotes want_to_read / retries 404 (even if cached status was reading) without writing global _
    local ob_settings = makeMemSettings()
    ob_settings:setLink("ob1", { edition_id = 600, title = "Offline Book", pages = 100, status = "reading" })
    local ob_status_calls, ob_hist_calls = 0, 0
    local ob_sync = Sync:new({
        setBookStatus = function(_self, _ed, st)
            if st == "reading" then
                ob_status_calls = ob_status_calls + 1
                return { ok = true }, 200
            end
            return nil, 400
        end,
        postHistory = function()
            ob_hist_calls = ob_hist_calls + 1
            if ob_hist_calls == 1 then return nil, 404, "not_found" end
            return { ok = true }, 200
        end,
    }, ob_settings, function() return 2000 end, function() return "2026-12-23" end)
    ob_sync:pushProgress("ob1", 0.3, { offline = true, force = true })
    local prev_global_underscore = rawget(_G, "_")
    local ob_res = ob_sync:flushOutbox()
    assert_eq(rawget(_G, "_"), prev_global_underscore, "flushOutbox does not clobber global _")
    assert_eq(ob_res.sent, 1, "flushOutbox sends queued progress after 404 promotion")
    assert_eq(ob_res.dropped, 0, "flushOutbox does not drop 404 progress")
    assert_eq(ob_status_calls, 1, "flushOutbox promotes to reading once even when cached status was reading")

    -- 13. drawBookDetail hides metadata row when is_linked=true but can_manage_metadata=false
    local no_doc_hub = SkoobHub:new({
        connected = true,
        page_stack = {
            {
                name = "book_detail",
                data = {
                    book = { edition_id = 89, title = "Sem Arquivo" },
                    details = { edition_id = 89, title = "Sem Arquivo" },
                    is_linked = true,
                    can_link = false,
                    can_manage_metadata = false,
                    metadata_applied = false,
                    history = {},
                },
            },
        },
        on_detail_sync = function() end,
        on_detail_apply_metadata = function() end,
    })
    no_doc_hub:init()
    no_doc_hub:paintTo(makeFakeBB(), 0, 0)
    local found_no_doc_meta = false
    for _i, hb in ipairs(no_doc_hub.hitboxes or {}) do
        if hb.id == "detail:apply_metadata" then found_no_doc_meta = true end
    end
    assert_eq(found_no_doc_meta, false, "detail hides metadata button when can_manage_metadata is false")

    -- 14. Main Menu settingsMenuItem includes Update book metadata submenu
    local menu_stub = makeMainStub("ask")
    local menu_item = menu_stub:settingsMenuItem()
    local found_meta_menu = nil
    for _i, sub in ipairs(menu_item.sub_item_table or {}) do
        if sub.text == "Metadados ao vincular" or sub.text == "Update book metadata" then
            found_meta_menu = sub
        end
    end
    assert_eq(found_meta_menu ~= nil, true, "settingsMenuItem includes Update book metadata submenu")
    assert_eq(#(found_meta_menu.sub_item_table or {}), 3, "Update book metadata submenu has 3 choices (Ask/Always/Never)")

    -- 15. Open linked book directly from Hub (Book Details & context sheet)
    local open_called_reader = nil
    local open_hub_closed = false
    local fake_hub = {
        cancelCoverQueue = function() end,
        currentPage = function() return nil end,
        refresh = function() end,
    }
    local orig_uim_close = package.loaded["ui/uimanager"].close
    package.loaded["ui/uimanager"].close = function(_self, w)
        if w == fake_hub then open_hub_closed = true end
        return orig_uim_close(_self, w)
    end
    local open_stub = makeMainStub("never")
    open_stub.digest = nil
    open_stub.active_hub = fake_hub
    open_stub.settings:setLink("dg_open", { edition_id = 777, title = "Duna", status = "reading", doc_path = "/books/duna.epub" })
    open_stub.fileExists = function(_self, p) return p == "/books/duna.epub" end
    open_stub.ui = {
        switchDocument = function(_self, p) open_called_reader = p end,
    }
    local open_res = open_stub:openLinkedBook(777)
    package.loaded["ui/uimanager"].close = orig_uim_close
    assert_eq(open_res.ok, true, "openLinkedBook succeeds when file exists")
    assert_eq(open_hub_closed, true, "openLinkedBook closes active_hub")
    assert_eq(open_stub.active_hub, nil, "openLinkedBook clears active_hub reference")
    assert_eq(open_called_reader, "/books/duna.epub", "openLinkedBook uses ui:switchDocument when in reader")

    -- Fallback to ReaderUI:showReader when in File Manager
    local show_reader_path = nil
    local orig_rui = package.preload["apps/reader/readerui"]
    package.loaded["apps/reader/readerui"] = nil
    package.preload["apps/reader/readerui"] = function()
        return { showReader = function(_self, p) show_reader_path = p end }
    end
    local fm_stub = makeMainStub("never")
    fm_stub.digest = nil
    fm_stub.settings:setLink("dg_fm", { edition_id = 778, title = "1984", doc_path = "/books/1984.epub" })
    fm_stub.fileExists = function() return true end
    fm_stub.ui = {}
    local fm_res = fm_stub:openLinkedBook(778)
    package.loaded["apps/reader/readerui"] = nil
    package.preload["apps/reader/readerui"] = orig_rui
    assert_eq(fm_res.ok, true, "openLinkedBook succeeds via ReaderUI:showReader")
    assert_eq(show_reader_path, "/books/1984.epub", "openLinkedBook calls ReaderUI:showReader in File Manager")

    -- Missing file prompts ConfirmBox and clearing path preserves edition_id & status
    local shown_confirm = nil
    local orig_uim_show = package.loaded["ui/uimanager"].show
    package.loaded["ui/uimanager"].show = function(_self, w) shown_confirm = w end
    local miss_stub = makeMainStub("never")
    miss_stub.digest = nil
    miss_stub.settings:setLink("dg_miss", { edition_id = 779, title = "Sumido", status = "reading", doc_path = "/books/moved.epub" })
    miss_stub.fileExists = function() return false end
    local miss_res = miss_stub:openLinkedBook(779)
    package.loaded["ui/uimanager"].show = orig_uim_show
    assert_eq(miss_res.ok, false, "openLinkedBook returns false when file missing")
    assert_eq(miss_res.reason, "missing_file", "openLinkedBook reports missing_file")
    assert_eq(shown_confirm ~= nil and type(shown_confirm.ok_callback) == "function", true, "missing file shows ConfirmBox")
    shown_confirm.ok_callback()
    local cleared_link = miss_stub.settings:getLink("dg_miss")
    assert_eq(cleared_link.doc_path, nil, "confirming clears saved doc_path")
    assert_eq(cleared_link.edition_id, 779, "confirming preserves edition_id")
    assert_eq(cleared_link.status, "reading", "confirming preserves status")

    -- Book Detail renders "Abrir livro" primary pill when can_open_book=true and is_linked=false
    local open_detail_called = 0
    local od_hub = SkoobHub:new({
        connected = true,
        page_stack = {
            {
                name = "book_detail",
                data = {
                    book = { edition_id = 777, title = "Duna" },
                    details = { edition_id = 777, title = "Duna" },
                    is_linked = false,
                    can_link = true,
                    can_open_book = true,
                    history = {},
                },
            },
        },
        on_detail_open_book = function() open_detail_called = open_detail_called + 1 end,
        on_detail_link = function() error("should prioritize open book over link") end,
    })
    od_hub:init()
    local od_bb = makeFakeBB()
    od_hub:paintTo(od_bb, 0, 0)
    local od_texts = {}
    for _i, op in ipairs(od_bb._ops) do
        if op.op == "text" and op.text ~= nil then od_texts[#od_texts + 1] = tostring(op.text) end
    end
    assert_eq(table.concat(od_texts, "\n"):find("Abrir livro", 1, true) ~= nil, true, "detail shows Abrir livro primary pill")
    for _i, hb in ipairs(od_hub.hitboxes or {}) do
        if hb.id == "detail:primary" then hb.callback() end
    end
    assert_eq(open_detail_called, 1, "detail:primary calls on_detail_open_book when can_open_book=true")

    -- Bookshelf context sheet includes "Abrir livro" when linked with doc_path and not open
    local ctx_widget = nil
    package.loaded["ui/uimanager"].show = function(_self, w) ctx_widget = w end
    local ctx_stub = makeMainStub("never")
    ctx_stub.digest = nil
    ctx_stub.settings:setLink("dg_ctx", { edition_id = 880, title = "Hobbit", doc_path = "/books/hobbit.epub" })
    ctx_stub:showShelfBookActions({ edition_id = 880, title = "Hobbit", status = "reading" })
    package.loaded["ui/uimanager"].show = orig_uim_show
    local has_open_action = false
    for _i, act in ipairs((ctx_widget and ctx_widget.actions) or {}) do
        if act.id == "open_book" then has_open_action = true end
    end
    assert_eq(has_open_action, true, "showShelfBookActions includes open_book action")

    -- 16. SkoobHub allows top-edge downward swipe to trigger menu/command center instead of scrolling
    local top_swipe_calls = 0
    local top_hub = SkoobHub:new({
        connected = true,
        active_tab = "shelf",
        scroll_state = { ["shelf:reading:grid"] = 300 },
        max_scroll = 600,
        scroll_page_step = 300,
        on_top_swipe = function(ges)
            top_swipe_calls = top_swipe_calls + 1
            return ges.direction == "south"
        end,
    })
    top_hub:init()
    assert_eq(top_hub.stop_events_propagation, nil, "SkoobHub does not set stop_events_propagation=true")
    local top_handled = top_hub:onSwipeHub(nil, { direction = "south", pos = { x = 300, y = 20 } })
    assert_eq(top_handled, true, "top-edge south swipe delegates to on_top_swipe")
    assert_eq(top_swipe_calls, 1, "on_top_swipe called for top-edge south swipe")
    assert_eq(top_hub:getScroll("shelf:reading:grid"), 300, "top-edge south swipe does not scroll list")

    -- When on_top_swipe is absent or returns false, top-edge south swipe returns false so active_widgets can handle it
    local pass_hub = SkoobHub:new({
        connected = true,
        active_tab = "shelf",
        scroll_state = { ["shelf:reading:grid"] = 300 },
        max_scroll = 600,
        scroll_page_step = 300,
    })
    pass_hub:init()
    assert_eq(pass_hub:onSwipeHub(nil, { direction = "south", pos = { x = 300, y = 20 } }), false, "top-edge south swipe passes through when unhandled")
    assert_eq(pass_hub:getScroll("shelf:reading:grid"), 300, "unhandled top-edge south swipe does not scroll")

    -- Mid-screen south swipe still scrolls up normally and does NOT trigger on_top_swipe
    local mid_handled = top_hub:onSwipeHub(nil, { direction = "south", pos = { x = 300, y = 400 } })
    assert_eq(mid_handled, true, "mid-screen south swipe scrolls up")
    assert_eq(top_swipe_calls, 1, "mid-screen south swipe does not call on_top_swipe")
    assert_eq(top_hub:getScroll("shelf:reading:grid"), 0, "mid-screen south swipe scrolled up")

    -- 17. linkBook asks for confirmation before overwriting an existing link to a different edition
    local replace_confirm = nil
    local on_linked_calls = 0
    local orig_show_rep = package.loaded["ui/uimanager"].show
    package.loaded["ui/uimanager"].show = function(_self, w) replace_confirm = w end
    local rep_stub = makeMainStub("never")
    rep_stub.settings:setLink("md5_test", { edition_id = 111, title = "Livro A", status = "reading" })
    local rep_res = rep_stub:linkBook({ edition_id = 222, title = "Livro B" }, {
        on_linked = function() on_linked_calls = on_linked_calls + 1 end,
    })
    package.loaded["ui/uimanager"].show = orig_show_rep
    assert_eq(rep_res, false, "linkBook pauses when open book is already linked to another edition")
    assert_eq(rep_stub.settings:getLink("md5_test").edition_id, 111, "existing link untouched before confirmation")
    assert_eq(on_linked_calls, 0, "on_linked not called before confirmation")
    assert_eq(replace_confirm ~= nil and type(replace_confirm.ok_callback) == "function", true, "ConfirmBox shown for replacing link")
    replace_confirm.ok_callback()
    assert_eq(rep_stub.settings:getLink("md5_test").edition_id, 222, "confirming replaces link with Book B")
    assert_eq(on_linked_calls, 1, "on_linked called after confirmation")

    -- Linking the SAME edition does not prompt ConfirmBox
    replace_confirm = nil
    package.loaded["ui/uimanager"].show = function(_self, w) replace_confirm = w end
    rep_stub:linkBook({ edition_id = 222, title = "Livro B" })
    package.loaded["ui/uimanager"].show = orig_show_rep
    assert_eq(replace_confirm, nil, "re-linking same edition does not prompt confirmation")

    -- 18. BookDetail with has_other_link=true shows outlined "Trocar edição vinculada" instead of solid "Vincular esta edição"
    local other_bb = makeFakeBB()
    local other_hub = SkoobHub:new({
        connected = true,
        page_stack = {
            {
                name = "book_detail",
                data = {
                    book = { edition_id = 222, title = "Livro B" },
                    details = { edition_id = 222, title = "Livro B" },
                    is_linked = false,
                    can_link = true,
                    has_other_link = true,
                    history = {},
                },
                callbacks = {
                    on_detail_link = function() end,
                },
            },
        },
    })
    other_hub:init()
    other_hub:paintTo(other_bb, 0, 0)
    local other_texts = {}
    for _i, op in ipairs(other_bb._ops) do
        if op.op == "text" and op.text ~= nil then other_texts[#other_texts + 1] = tostring(op.text) end
    end
    assert_eq(table.concat(other_texts, "\n"):find("Trocar edição vinculada", 1, true) ~= nil, true, "detail shows Trocar edição vinculada when open book has another link")

    -- 19. Per-page callbacks: popping from Book B back to Book A restores Book A's callbacks
    local cb_log = {}
    local stack_hub = SkoobHub:new({ connected = true })
    stack_hub:init()
    stack_hub:pushPage("book_detail", { book = { edition_id = 111, title = "A" } }, {
        on_detail_status = function() cb_log[#cb_log + 1] = "status:A" end,
        on_detail_sync = function() cb_log[#cb_log + 1] = "sync:A" end,
    })
    stack_hub.on_detail_status()
    stack_hub:pushPage("book_detail", { book = { edition_id = 222, title = "B" } }, {
        on_detail_status = function() cb_log[#cb_log + 1] = "status:B" end,
    })
    stack_hub.on_detail_status()
    assert_eq(stack_hub.on_detail_sync, nil, "Book B page does not inherit Book A's on_detail_sync")
    stack_hub:popPage()
    stack_hub.on_detail_status()
    stack_hub.on_detail_sync()
    assert_eq(table.concat(cb_log, ","), "status:A,status:B,status:A,sync:A", "popPage restores Book A's exact callbacks")
end)();

-- Reading dates, finished books & sync robustness tests
(function()
    local Stats = require("skoob_stats")

    -- 1. Date parsing & formatting (including pre-1970 and UTC timezone shift)
    assert_eq(Stats.parseDate("01/12/2026"), "2026-12-01", "parseDate DD/MM/YYYY")
    assert_eq(Stats.parseDate("2026-12-05"), "2026-12-05", "parseDate YYYY-MM-DD")
    assert_eq(Stats.parseDate("2026-12-01T00:00:00.000-03:00"), "2026-12-01", "parseDate ISO -03:00 same day")
    assert_eq(Stats.parseDate("2026-11-30T21:00:00.000-03:00"), "2026-12-01", "parseDate ISO -03:00 UTC day rollover")
    assert_eq(Stats.parseDate("2026-12-01T03:00:00.000Z"), "2026-12-01", "parseDate ISO Z")
    assert_eq(Stats.parseDate("2026-12-01T01:00:00.000+03:00"), "2026-11-30", "parseDate ISO +03:00 UTC previous day")
    assert_eq(Stats.parseDate("29/02/2024"), "2024-02-29", "parseDate leap year valid")
    assert_eq(Stats.parseDate("29/02/2026"), nil, "parseDate non-leap year invalid")
    assert_eq(Stats.parseDate("31/02/2026"), nil, "parseDate invalid Feb 31")
    assert_eq(Stats.parseDate("15/06/1965"), "1965-06-15", "parseDate pre-epoch 1965 works without os.time")
    assert_eq(Stats.parseDate("31/12/1949"), nil, "parseDate rejects year < 1950")
    assert_eq(Stats.parseDate("26/12/2026", { max_date = "2026-12-25" }), nil, "parseDate rejects future date")
    assert_eq(Stats.toSkoobIso("2026-12-01"), "2026-12-01T00:00:00.000-03:00", "toSkoobIso exact Skoob 5.7.1 format")
    assert_eq(Stats.formatDisplay("2026-12-01"), "01/12/2026", "formatDisplay BR")
    assert_eq(Stats.formatRange("2026-12-01", "2026-12-05"), "01/12/2026 – 05/12/2026", "formatRange both")
    assert_eq(Stats.formatRange("2026-12-01", nil), "Início: 01/12/2026", "formatRange start only")
    assert_eq(Stats.formatRange(nil, "2026-12-05"), "Término: 05/12/2026", "formatRange finish only")
    assert_eq(Stats.formatRange(nil, nil), nil, "formatRange empty")

    -- 2. extractReadingDates with mock SQLite (Reddit user case: finished Dec 1-5, reopened Dec 25)
    local last_sql = {}
    local function makeFakeSqlite(rows_before, rows_all)
        return function(_path, _mode)
            return {
                exec = function(_self, sql)
                    last_sql[#last_sql + 1] = sql
                    if sql:find("FROM book", 1, true) then
                        return { { "7" } }
                    end
                    local rows = sql:find("start_time <", 1, true) and rows_before or rows_all
                    if not rows or #rows == 0 then
                        return nil
                    end
                    local c1, c2, c3, c4 = {}, {}, {}, {}
                    for i, r in ipairs(rows) do
                        c1[i] = r[1]; c2[i] = r[2]; c3[i] = r[3]; c4[i] = r[4]
                    end
                    return { c1, c2, c3, c4 }
                end,
                close = function() end,
            }
        end
    end

    local d_reddit = Stats.extractReadingDates("md5_old", {
        db_path = "/fake/statistics.sqlite3",
        today = "2026-12-25",
        is_finished = true,
        exclude_after_ts = 1798220000,
        doc_summary = { skoob_status = "read", modified = "2026-12-25" },
        sqlite_open = makeFakeSqlite(
            {
                { "2026-11-20", 5, 1, 0.01 },   -- 5s accidental glance -> noise ignored
                { "2026-12-01", 900, 20, 0.25 },
                { "2026-12-05", 1200, 30, 1.0 },
            },
            {
                { "2026-11-20", 5, 1, 0.01 },
                { "2026-12-01", 900, 20, 0.25 },
                { "2026-12-05", 1200, 30, 1.0 },
                { "2026-12-25", 10, 1, 1.0 },
            }
        ),
    })
    assert_eq(d_reddit.started_at, "2026-12-01", "extractReadingDates ignores 5s noise day")
    assert_eq(d_reddit.finished_at, "2026-12-05", "extractReadingDates ignores today reopen and prefers last_day over summary_mod==today")
    assert_eq(d_reddit.source, "statistics", "extractReadingDates reports statistics source")

    -- Fallback to summary.modified when SQLite unavailable
    local d_fallback = Stats.extractReadingDates("md5_old", {
        db_path = "/fake/missing.sqlite3",
        today = "2026-12-25",
        is_finished = true,
        doc_summary = { skoob_status = "read", modified = "2026-12-04" },
        sqlite_open = function() return nil end,
    })
    assert_eq(d_fallback.started_at, nil, "summary fallback leaves started_at nil")
    assert_eq(d_fallback.finished_at, "2026-12-04", "summary fallback uses summary.modified")
    assert_eq(d_fallback.source, "summary", "summary fallback reports summary source")

    -- Reread filtering with since_date
    local d_reread = Stats.extractReadingDates("md5_rr", {
        db_path = "/fake/statistics.sqlite3",
        today = "2026-12-25",
        is_finished = true,
        since_date = "2026-12-10",
        sqlite_open = makeFakeSqlite({}, {
            { "2026-01-05", 600, 20, 0.5 },
            { "2026-01-10", 600, 20, 1.0 },
            { "2026-12-12", 800, 25, 0.4 },
            { "2026-12-20", 900, 30, 1.0 },
        }),
    })
    assert_eq(d_reread.started_at, "2026-12-12", "reread since_date filters older read")
    assert_eq(d_reread.finished_at, "2026-12-20", "reread keeps new finish date")

    -- Whole book read today: exclude_after_ts returns empty -> retries without filter
    local d_today = Stats.extractReadingDates("md5_today", {
        db_path = "/fake/statistics.sqlite3",
        today = "2026-12-25",
        is_finished = true,
        exclude_after_ts = 1798220000,
        sqlite_open = makeFakeSqlite({}, {
            { "2026-12-25", 1800, 120, 1.0 },
        }),
    })
    assert_eq(d_today.started_at, "2026-12-25", "whole book read today falls back to full query")
    assert_eq(d_today.finished_at, "2026-12-25", "whole book read today sets finished_at")

    -- 3. PositionTracker anti-jump
    local tracker = Stats.newPositionTracker(0.20, 200) -- tol = max(0.01, 5/200=0.025)
    tracker:observe(0.22)
    assert_eq(tracker:confirmedPercent(), 0.22, "small forward move updates anchor")
    tracker:observe(0.85) -- jump to endnotes
    assert_eq(tracker:confirmedPercent(), 0.22, "large jump ignored")
    assert_eq(tracker:hasPendingJump(), true, "jump marked pending")
    tracker:observe(0.23) -- returned near anchor
    assert_eq(tracker:confirmedPercent(), 0.23, "returning near anchor cancels jump")
    assert_eq(tracker:hasPendingJump(), false, "jump cleared after returning")
    tracker:observe(0.50)
    tracker:observe(0.51)
    tracker:observe(0.52)
    assert_eq(tracker:confirmedPercent(), 0.23, "2 turns after jump not confirmed yet")
    tracker:observe(0.53)
    assert_eq(tracker:confirmedPercent(), 0.53, "3 small turns after jump confirm new anchor")

    -- 4. API getReadingDates & setReadingDates contract
    local captured = {}
    local rd_settings = makeMemSettings()
    rd_settings:setTokens(VALID_JWT, VALID_JWT, "42")
    local rd_api = Api:new(rd_settings, function() end, {
        now = function() return 1000 end,
        http_request = function(req)
            captured[#captured + 1] = { method = req.method, url = req.url }
            req.sink('{"ok":true}')
            return 1, 200
        end,
    })
    local raw_bodies = {}
    local orig_raw = rd_api.rawRequest
    rd_api.rawRequest = function(self, method, path, body, query, tok, timeout, options)
        raw_bodies[#raw_bodies + 1] = { method = method, path = path, body = body, expect_json = options and options.expect_json }
        return orig_raw(self, method, path, body, query, tok, timeout, options)
    end
    rd_api:getReadingDates(777)
    rd_api:setReadingDates(777, { { started_at = "2026-12-01T00:00:00.000-03:00", finished_at = "2026-12-05T00:00:00.000-03:00" } })
    assert_eq(captured[1].method, "GET", "getReadingDates uses GET")
    assert_eq(captured[1].url, "https://prd-api.skoob.com.br/api/v1/book/777/reading-dates", "getReadingDates exact path")
    assert_eq(captured[2].method, "PUT", "setReadingDates uses PUT")
    assert_eq(captured[2].url, "https://prd-api.skoob.com.br/api/v1/book/777/reading-dates", "setReadingDates exact path")
    assert_eq(raw_bodies[2].expect_json, false, "setReadingDates sets expect_json=false")
    assert_eq(raw_bodies[2].body.dates[1].started_at, "2026-12-01T00:00:00.000-03:00", "setReadingDates wraps dates array")

    -- 5. Sync.mergeReadingDates
    local m1 = Sync.mergeReadingDates({}, { started_at = "2026-12-01", finished_at = "2026-12-05" }, { today = "2026-12-25" })
    assert_eq(m1.changed, true, "merge empty creates entry")
    assert_eq(m1.payload[1].id, nil, "new entry omits id")
    assert_eq(m1.payload[1].started_at, "2026-12-01T00:00:00.000-03:00", "merge serializes started_at ISO")
    assert_eq(m1.payload[1].finished_at, "2026-12-05T00:00:00.000-03:00", "merge serializes finished_at ISO")

    -- Entry auto-created today by Skoob is replaced preserving id
    local m2 = Sync.mergeReadingDates(
        { { id = "d1", started_at = "2026-12-25T00:00:00.000-03:00", finished_at = "2026-12-25T00:00:00.000-03:00" } },
        { started_at = "2026-12-01", finished_at = "2026-12-05" },
        { today = "2026-12-25", overwrite_existing = true }
    )
    assert_eq(m2.changed, true, "auto-today entry updated")
    assert_eq(m2.payload[1].id, "d1", "existing id preserved")
    assert_eq(m2.payload[1].started_at, "2026-12-01T00:00:00.000-03:00", "auto-today started_at replaced")
    assert_eq(m2.payload[1].finished_at, "2026-12-05T00:00:00.000-03:00", "auto-today finished_at replaced")

    -- Historical entry NOT overwritten when overwrite_existing=false
    local m3 = Sync.mergeReadingDates(
        { { id = "d_old", started_at = "2025-05-01T00:00:00.000-03:00", finished_at = "2025-05-10T00:00:00.000-03:00" } },
        { started_at = "2026-12-01" },
        { today = "2026-12-25", overwrite_existing = false }
    )
    assert_eq(m3.changed, false, "historical entry untouched when overwrite_existing=false")

    -- Reread mode appends 2nd entry without removing 1st
    local m4 = Sync.mergeReadingDates(
        { { id = "d_1", started_at = "2025-01-01T00:00:00.000-03:00", finished_at = "2025-01-15T00:00:00.000-03:00" } },
        { started_at = "2026-12-01", finished_at = "2026-12-25" },
        { mode = "reread", today = "2026-12-25" }
    )
    assert_eq(#m4.payload, 2, "reread appends second entry")
    assert_eq(m4.payload[1].id, "d_1", "reread keeps first read intact")
    assert_eq(m4.payload[2].id, nil, "reread new entry has no id")

    -- Unchanged detection & invalid order
    local m5 = Sync.mergeReadingDates(
        { { id = "d1", started_at = "2026-12-01T00:00:00.000-03:00", finished_at = "2026-12-05T00:00:00.000-03:00" } },
        { started_at = "2026-12-01", finished_at = "2026-12-05" },
        { today = "2026-12-25", overwrite_existing = true }
    )
    assert_eq(m5.changed, false, "identical dates report changed=false")
    local m6 = Sync.mergeReadingDates({}, { started_at = "2026-12-10", finished_at = "2026-12-05" }, {})
    assert_eq(m6.err, "invalid_order", "finished < started rejected")

    -- 6. Sync:syncFinishedBook never posts history, orders outbox status -> reading_dates
    local op_log = {}
    local f_settings = makeMemSettings()
    f_settings:setLink("dg_fin", { edition_id = 300, title = "Duna", pages = 500, status = "reading" })
    local f_api = {
        remote_dates = { { id = "r1", started_at = "2026-12-25T00:00:00.000-03:00", finished_at = "2026-12-25T00:00:00.000-03:00" } },
        postHistory = function()
            op_log[#op_log + 1] = "POST_HISTORY"
            error("syncFinishedBook must NOT call postHistory")
        end,
        setBookStatus = function(_self, eid, st)
            op_log[#op_log + 1] = "STATUS:" .. tostring(eid) .. ":" .. tostring(st)
            return { ok = true }, 200
        end,
        getReadingDates = function(_self, eid)
            op_log[#op_log + 1] = "GET_DATES:" .. tostring(eid)
            return { items = { { id = "r1", started_at = "2026-12-25T00:00:00.000-03:00", finished_at = "2026-12-25T00:00:00.000-03:00" } } }, 200
        end,
        setReadingDates = function(_self, eid, dates)
            op_log[#op_log + 1] = "PUT_DATES:" .. tostring(eid) .. ":" .. dates[1].started_at .. ":" .. dates[1].finished_at
            return { ok = true }, 200
        end,
        setBookRating = function(_self, eid, r)
            op_log[#op_log + 1] = "RATING:" .. tostring(eid) .. ":" .. tostring(r)
            return { ok = true }, 200
        end,
    }
    local f_sync = Sync:new(f_api, f_settings, function() return 1000 end, function() return "2026-12-25" end)
    local f_res = f_sync:syncFinishedBook("dg_fin", {
        started_at = "2026-12-01",
        finished_at = "2026-12-05",
        rating = 5,
    })
    assert_eq(f_res.state, "sent", "syncFinishedBook succeeds")
    assert_eq(table.concat(op_log, "|"),
        "STATUS:300:read|GET_DATES:300|PUT_DATES:300:2026-12-01T00:00:00.000-03:00:2026-12-05T00:00:00.000-03:00|RATING:300:5",
        "syncFinishedBook calls status -> get/put reading-dates -> rating without postHistory")

    -- Offline outbox ordering: status stays BEFORE reading_dates even when queued later
    local q_settings = makeMemSettings()
    q_settings:setLink("dg_q", { edition_id = 400, title = "1984", pages = 300, status = "reading" })
    local q_sync = Sync:new(f_api, q_settings, function() return 1000 end, function() return "2026-12-25" end)
    q_sync:syncReadingDates("dg_q", { started_at = "2026-12-01", finished_at = "2026-12-05" }, { offline = true })
    q_sync:setStatus("dg_q", "read", { offline = true })
    assert_eq(q_settings:outbox()[1].type, "status", "status placed before reading_dates in outbox")
    assert_eq(q_settings:outbox()[2].type, "reading_dates", "reading_dates kept after status in outbox")
    op_log = {}
    local q_flush = q_sync:flushOutbox()
    assert_eq(q_flush.sent, 2, "flushOutbox sends status and reading_dates")
    assert_eq(op_log[1], "STATUS:400:read", "flushOutbox executes status first")
    assert_eq(op_log[2], "GET_DATES:400", "flushOutbox executes reading_dates second")

    -- 7. pushProgress auto-skip finished & anti-regression & rereading reset
    local p_settings = makeMemSettings()
    p_settings:setLink("dg_p", { edition_id = 500, title = "Livro", pages = 200, status = "read", last_progress_type = "pages", last_progress_value = 200 })
    local p_api = {
        postHistory = function() return { ok = true }, 200 end,
        setBookStatus = function() return { ok = true }, 200 end,
        getBookHistory = function() return { items = {} }, 200 end,
    }
    local p_sync = Sync:new(p_api, p_settings, function() return 1000 end, function() return "2026-12-25" end)
    local sk = p_sync:pushProgress("dg_p", 0.5, { auto = true })
    assert_eq(sk.state, "skipped_finished", "auto pushProgress skips read book")

    p_settings:setLink("dg_reg", { edition_id = 501, title = "Livro 2", pages = 200, status = "reading", last_progress_type = "pages", last_progress_value = 120, remote_progress_pct = 0.60 })
    local reg = p_sync:pushProgress("dg_reg", 0.25)
    assert_eq(reg.state, "regressed", "pushProgress blocks regression below local/remote progress")
    local reg_ok = p_sync:pushProgress("dg_reg", 0.25, { allow_regression = true })
    assert_eq(reg_ok.state, "sent", "pushProgress allows regression when explicitly confirmed")

    p_sync:setStatus("dg_reg", "rereading")
    local rr_link = p_settings:getLink("dg_reg")
    assert_eq(rr_link.last_progress_value, nil, "rereading resets last_progress_value")
    assert_eq(rr_link.remote_progress_pct, nil, "rereading resets remote_progress_pct")
    assert_eq(rr_link.synced_finished, nil, "rereading clears synced_finished")
    assert_eq(rr_link.reread_since, "2026-12-25", "rereading records reread_since")

    -- 8. main.lua integration: linkBook finished prompt, settings parity, BookDetail & Queue rendering
    local Skoob = require("main")
    local SkoobHub = require("skoob_hub")
    local shown_widgets = {}
    local orig_show = package.loaded["ui/uimanager"].show
    package.loaded["ui/uimanager"].show = function(_self, w) shown_widgets[#shown_widgets + 1] = w end

    local m_settings = makeMemSettings()
    m_settings:setTokens(VALID_JWT, VALID_JWT, "42")
    m_settings:setMetadataSyncMode("never")
    local stub = setmetatable({
        settings = m_settings,
        digest = "md5_fin",
        ui = {
            document = { file = "/books/done.epub" },
            doc_settings = {
                readSetting = function(_self, k)
                    if k == "summary" then
                        return { status = "complete", modified = "2026-12-05", rating = 4 }
                    end
                    return nil
                end,
            },
        },
        covers = { cachedPath = function() return nil end, download = function() return nil end },
        api = {
            getBookOptions = function() return { pages = 300, status = "reading", rating = 0 } end,
            getBookHistory = function() return { items = { { history = { progress = 30 } } } } end,
            getReadingDates = function() return { items = {} } end,
            setReadingDates = function() return { ok = true }, 200 end,
            setBookStatus = function() return { ok = true }, 200 end,
            setBookRating = function() return { ok = true }, 200 end,
            postHistory = function() return { ok = true }, 200 end,
        },
        isOnline = function() return true end,
        scheduleIntervalSync = function() end,
        scheduleCoverDownload = function() end,
        cancelTask = function() return nil end,
        notify = function() end,
    }, { __index = Skoob })
    stub.sync = Sync:new(stub.api, m_settings, function() return 1000 end, function() return "2026-12-25" end)

    shown_widgets = {}
    stub:linkBook({ edition_id = 700, title = "Livro Pronto", pages = 300, status = "reading" })
    local found_fin_sheet = false
    for _i, w in ipairs(shown_widgets) do
        if type(w.actions) == "table" then
            for _j, act in ipairs(w.actions) do
                if act.id == "sync_read" then found_fin_sheet = true end
            end
        end
    end
    assert_eq(found_fin_sheet, true, "linkBook prompts finished book sync when KOReader status is complete")

    -- Settings parity: both buildSettingsRows and settingsMenuItem have sync_reading_dates and sync_koreader_status
    local rows = stub:buildSettingsRows()
    local has_row_dates, has_row_status = false, false
    for _i, r in ipairs(rows) do
        if r.key == "sync_reading_dates" then has_row_dates = true end
        if r.key == "sync_koreader_status" then has_row_status = true end
    end
    assert_eq(has_row_dates, true, "buildSettingsRows includes sync_reading_dates")
    assert_eq(has_row_status, true, "buildSettingsRows includes sync_koreader_status")

    local menu_sub = stub:settingsMenuItem().sub_item_table
    local has_menu_dates, has_menu_status = false, false
    for _i, item in ipairs(menu_sub) do
        if item.text == "Sincronizar datas de leitura" then has_menu_dates = true end
        if item.text == "Sincronizar status e nota do KOReader" then has_menu_status = true end
    end
    assert_eq(has_menu_dates, true, "settingsMenuItem includes sync_reading_dates")
    assert_eq(has_menu_status, true, "settingsMenuItem includes sync_koreader_status")

    -- syncKoreaderSummaryIfChanged detects native status/rating changes and respects toggle off
    local sr_link = m_settings:getLink("md5_fin")
    sr_link.last_koreader_status = "reading"
    sr_link.last_koreader_rating = nil
    m_settings:setLink("md5_fin", sr_link)
    local sr = stub:syncKoreaderSummaryIfChanged({})
    assert_eq(sr ~= nil and sr.synced_finished == true, true, "syncKoreaderSummaryIfChanged syncs complete book")
    assert_eq(m_settings:getLink("md5_fin").status, "read", "syncKoreaderSummaryIfChanged updated status to read")
    assert_eq(m_settings:getLink("md5_fin").rating, 4, "syncKoreaderSummaryIfChanged synced rating=4")
    m_settings:set("sync_koreader_status", false)
    assert_eq(stub:syncKoreaderSummaryIfChanged({}), nil, "syncKoreaderSummaryIfChanged respects toggle off")

    package.loaded["ui/uimanager"].show = orig_show

    -- BookDetail renders reading dates row & hitbox detail:dates, and popPage restores on_detail_dates
    local d_bb = makeFakeBB()
    local dates_tapped = 0
    local d_hub = SkoobHub:new({
        connected = true,
        page_stack = {
            {
                name = "book_detail",
                data = {
                    book = { edition_id = 700, title = "Livro Pronto" },
                    details = { edition_id = 700, title = "Livro Pronto" },
                    reading_dates = { { id = "1", started_at = "2026-12-01", finished_at = "2026-12-05" } },
                    history = {},
                },
                callbacks = {
                    on_detail_dates = function() dates_tapped = dates_tapped + 1 end,
                },
            },
        },
    })
    d_hub:init()
    d_hub:paintTo(d_bb, 0, 0)
    local found_dates_hit = false
    for _i, hb in ipairs(d_hub.hitboxes or {}) do
        if hb.id == "detail:dates" then
            found_dates_hit = true
            hb.callback()
        end
    end
    assert_eq(found_dates_hit, true, "BookDetail registers detail:dates hitbox")
    assert_eq(dates_tapped, 1, "detail:dates invokes on_detail_dates")
    local d_texts = {}
    for _i, op in ipairs(d_bb._ops) do
        if op.op == "text" and op.text ~= nil then d_texts[#d_texts + 1] = tostring(op.text) end
    end
    assert_eq(table.concat(d_texts, "\n"):find("01/12/2026 – 05/12/2026", 1, true) ~= nil, true, "BookDetail renders formatted reading dates")

    -- Queue renders reading_dates entry
    local q_bb = makeFakeBB()
    local q_hub = SkoobHub:new({
        connected = true,
        active_tab = "queue",
        outbox = { { type = "reading_dates", title = "1984", started_at = "2026-12-01", finished_at = "2026-12-05" } },
        pending_count = 1,
    })
    q_hub:init()
    q_hub:paintTo(q_bb, 0, 0)
    local q_texts = {}
    for _i, op in ipairs(q_bb._ops) do
        if op.op == "text" and op.text ~= nil then q_texts[#q_texts + 1] = tostring(op.text) end
    end
    assert_eq(table.concat(q_texts, "\n"):find("01/12/2026 – 05/12/2026", 1, true) ~= nil, true, "Queue renders reading_dates entry")

    -- Dialogs.withLoading forwards 4 return values including nil in the middle
    local Dialogs = require("skoob_dialogs")
    local w1, w2, w3, w4 = Dialogs.withLoading("Test…", function()
        return "a", nil, "c", { { started_at = "2026-12-01" } }
    end)
    assert_eq(w1, "a", "withLoading forwards 1st value")
    assert_eq(w2, nil, "withLoading forwards nil 2nd value")
    assert_eq(w3, "c", "withLoading forwards 3rd value")
    assert_eq(type(w4) == "table" and w4[1].started_at == "2026-12-01", true, "withLoading forwards 4th value")
end)();

-- Quotes module, API, Sync offline queue, and Hub UI tests
(function()
    local Quotes = require("skoob_quotes")
    local Api = require("skoob_api")
    local I18n = require("skoob_i18n")
    local Settings = require("skoob_settings")
    local Sync = require("skoob_sync")
    local SkoobHub = require("skoob_hub")
    local json = require("json")
    local _ = I18n._
    local T = I18n.T

    -- Color mapping
    assert_eq(Quotes.mapColor("blue"), "#0372C6", "map blue")
    assert_eq(Quotes.mapColor("cyan"), "#0372C6", "map cyan -> blue")
    assert_eq(Quotes.mapColor("yellow"), "#D19C00", "map yellow")
    assert_eq(Quotes.mapColor("red"), "#D9005C", "map red -> pink")
    assert_eq(Quotes.mapColor("purple"), "#6430F7", "map purple")
    assert_eq(Quotes.mapColor("orange"), "#CC5802", "map orange")
    assert_eq(Quotes.mapColor("green"), "#00825D", "map green")
    assert_eq(Quotes.mapColor("olive"), "#00825D", "map olive -> green")
    assert_eq(Quotes.mapColor("gray"), "#536471", "map gray -> dark gray")
    assert_eq(Quotes.mapColor("unknown", "#D19C00"), "#D19C00", "map unknown uses fallback")
    assert_eq(Quotes.mapColor(nil, nil), "#0372C6", "map nil defaults to blue")

    -- Hash stability & location/description formatting
    local h1 = Quotes.hashText("  O pequeno   príncipe\n")
    local h2 = Quotes.hashText("o pequeno príncipe")
    assert_eq(type(h1) == "string" and #h1 == 8, true, "hashText returns 8-char hex")
    assert_eq(h1, h2, "hashText normalizes whitespace and case")

    local item = { pageno = 42, chapter = "Cap. 3" }
    local p42 = T(_("p. %1"), "42")
    assert_eq(Quotes.formatLocation(item), p42 .. " • Cap. 3", "formatLocation pageno + chapter")
    assert_eq(Quotes.buildDescription("Boa frase", item, false), "Boa frase", "buildDescription excludes location by default")
    assert_eq(Quotes.buildDescription("Boa frase", item, true), "Boa frase (" .. p42 .. " • Cap. 3)", "buildDescription appends location")
    assert_eq(Quotes.buildDescription("", item, true), p42 .. " • Cap. 3", "buildDescription location only")

    -- Local highlight extraction & dedup & sorting
    local highlights = Quotes.extractLocalHighlights({
        annotations = {
            { text = "Segunda", pageno = 20, color = "green", note = "Nota 2" },
            { text = "", pageno = 5 }, -- bookmark without text
            { text = "Temp", is_tmp = true, pageno = 1 },
            { text = "Primeira", pageno = 10, color = "yellow" },
            { text = "  primeira  ", pageno = 12, color = "red" }, -- duplicate text
        },
        default_color = "#0372C6",
    })
    assert_eq(#highlights, 2, "extractLocalHighlights filters bookmarks/tmp/dups")
    assert_eq(highlights[1].text, "Primeira", "extractLocalHighlights sorts by pageno")
    assert_eq(highlights[1].color, "#D19C00", "extractLocalHighlights maps color")
    assert_eq(highlights[2].text, "Segunda", "second highlight sorted")

    -- Remote quote normalization & user ownership filter
    local remote_items = Quotes.extractRemoteQuotes({
        items = {
            { id = "q1", editionId = 99, title = "Primeira", text = "Meu comentário", color = "#D19C00", user = { id = "42", username = "me" } },
            { id = "q2", editionId = 99, title = "De outro", text = "Outro", color = "#0372C6", user = { id = "99", username = "other" } },
        },
    })
    local mine = Quotes.filterUserQuotes(remote_items, { id = "42", username = "me" })
    assert_eq(#mine, 1, "filterUserQuotes keeps only own quotes")
    assert_eq(mine[1].id, "q1", "filterUserQuotes matches user.id")

    local annotated = Quotes.annotateLocalHighlights(highlights, {
        [highlights[2].key] = { skipped = true },
    }, mine)
    assert_eq(annotated[1].synced, true, "remote match marks local highlight synced")
    assert_eq(annotated[1].feed_id, "q1", "remote match attaches feed_id")
    assert_eq(annotated[2].synced, false, "skipped highlight is not marked synced")
    assert_eq(annotated[2].skipped, true, "skipped flag preserved")

    -- Settings defaultQuoteColor validation
    local q_settings = makeMemSettings()
    q_settings:setTokens(VALID_JWT, VALID_JWT, "42")
    q_settings:setUser({ id = "42", username = "me" })
    assert_eq(q_settings:defaultQuoteColor(), "#0372C6", "default quote color is blue")
    q_settings:setDefaultQuoteColor("#D9005C")
    assert_eq(q_settings:defaultQuoteColor(), "#D9005C", "valid quote color saved")
    q_settings:setDefaultQuoteColor("#123456")
    assert_eq(q_settings:defaultQuoteColor(), "#D9005C", "invalid quote color ignored")

    -- API contract check for all 4 quote endpoints
    local calls = {}
    local q_api = Api:new(q_settings, nil, {
        http_request = function(req)
            calls[#calls + 1] = req
            if req.method == "GET" and req.url:find("/quotes", 1, true) then
                req.sink('{"items":[{"id":"feed-77","editionId":555,"title":"Frase teste","text":"Nota","color":"#D19C00","user":{"id":"42"}}]}')
                return 1, 200
            end
            return 1, 200
        end,
        now = function() return 1000 end,
    })

    local g_resp = q_api:getBookQuotes(555, 2, 10)
    assert_eq(g_resp ~= nil, true, "getBookQuotes succeeds")
    assert_eq(calls[#calls].method, "GET", "getBookQuotes uses GET")
    assert_eq(calls[#calls].url:find("v1/book/555/quotes", 1, true) ~= nil, true, "getBookQuotes path")
    assert_eq(calls[#calls].url:find("page=2", 1, true) ~= nil and calls[#calls].url:find("limit=10", 1, true) ~= nil, true, "getBookQuotes query params")

    q_api:createBookQuote(555, "Frase", "Obs", "#D19C00")
    assert_eq(calls[#calls].method, "POST", "createBookQuote uses POST")
    assert_eq(calls[#calls].url:find("v1/book/quotes", 1, true) ~= nil, true, "createBookQuote path")

    q_api:updateBookQuote("feed-77", 555, "Frase 2", "Obs 2", "#00825D")
    assert_eq(calls[#calls].method, "PUT", "updateBookQuote uses PUT")
    assert_eq(calls[#calls].url:find("v1/book/quotes/feed-77", 1, true) ~= nil, true, "updateBookQuote path")

    q_api:deleteBookQuote(555, "feed-77")
    assert_eq(calls[#calls].method, "DELETE", "deleteBookQuote uses DELETE")
    assert_eq(calls[#calls].url:find("v1/book/555/quotes/feed-77", 1, true) ~= nil, true, "deleteBookQuote path")

    -- Sync CRUD + fallback ID lookup + offline queue coalescing
    local q_sync = Sync:new(q_api, q_settings)
    q_settings:setLink("digest-q", { edition_id = 555, title = "Dom Casmurro" })
    local c_res = q_sync:createQuote("digest-q", 555, { title = "Frase teste", description = "Nota", color = "#D19C00" })
    assert_eq(c_res.state, "sent", "createQuote sent online")
    assert_eq(c_res.feed_id, "feed-77", "createQuote resolves feed_id via GET fallback")
    local saved_link = q_settings:getLink("digest-q")
    assert_eq(saved_link.quote_map[c_res.quote_key].feed_id, "feed-77", "quote_map stores feed_id")

    -- Offline create + update merges; offline delete cancels unsent create
    local off_c = q_sync:createQuote("digest-q", 555, { title = "Offline frase", description = "", color = "#0372C6" }, { offline = true })
    assert_eq(off_c.state, "queued", "offline createQuote queued")
    q_sync:updateQuote("digest-q", 555, "tmp", { key = off_c.quote_key, title = "Offline frase edit", description = "Nova nota", color = "#6430F7" }, { offline = true })
    assert_eq(#q_settings:outbox(), 1, "offline update merges into pending create")
    assert_eq(q_settings:outbox()[1].quote_description, "Nova nota", "merged quote keeps updated description")
    q_sync:deleteQuote("digest-q", 555, "tmp", off_c.quote_key, { offline = true })
    assert_eq(#q_settings:outbox(), 0, "offline delete cancels unsent create")

    -- Flush outbox sends quote_create/update/delete
    q_sync:createQuote("digest-q", 555, { title = "Fila 1", description = "", color = "#0372C6" }, { offline = true })
    q_sync:updateQuote("digest-q", 555, "feed-77", { title = "Frase teste", description = "Upd", color = "#00825D" }, { offline = true })
    q_sync:deleteQuote("digest-q", 555, "feed-88", "k88", { offline = true })
    local f_res = q_sync:flushOutbox()
    assert_eq(f_res.sent, 3, "flushOutbox sends all 3 quote operations")
    assert_eq(f_res.remaining, 0, "outbox empty after flush")

    -- Hub UI renders Quotes button in BookDetail, Quotes page, and quote entries in Queue
    local d_bb = makeFakeBB()
    local d_hub = SkoobHub:new({
        connected = true,
        page_stack = {
            {
                name = "book_detail",
                data = {
                    book = { edition_id = 555, title = "Dom Casmurro" },
                    is_linked = true,
                    local_highlights_count = 3,
                },
                callbacks = {
                    on_detail_quotes = function() end,
                },
            },
        },
    })
    d_hub:init()
    d_hub:paintTo(d_bb, 0, 0)
    local d_texts = {}
    for _i, op in ipairs(d_bb._ops) do
        if op.op == "text" and op.text ~= nil then d_texts[#d_texts + 1] = tostring(op.text) end
    end
    assert_eq(table.concat(d_texts, "\n"):find(T(_("Quotes (%1)"), "3"), 1, true) ~= nil, true, "BookDetail renders Quotes button with count")

    local qt_bb = makeFakeBB()
    local qt_hub = SkoobHub:new({
        connected = true,
        page_stack = {
            {
                name = "quotes",
                data = {
                    edition_id = 555,
                    tab = "local",
                    local_items = annotated,
                    remote_items = mine,
                },
            },
        },
    })
    qt_hub:init()
    qt_hub:paintTo(qt_bb, 0, 0)
    local qt_texts = {}
    for _i, op in ipairs(qt_bb._ops) do
        if op.op == "text" and op.text ~= nil then qt_texts[#qt_texts + 1] = tostring(op.text) end
    end
    local qt_joined = table.concat(qt_texts, "\n")
    assert_eq(qt_joined:find(T(_("Highlights (%1)"), "2"), 1, true) ~= nil, true, "Quotes page renders Highlights tab")
    assert_eq(qt_joined:find(T(_("Skoob (%1)"), "1"), 1, true) ~= nil, true, "Quotes page renders Skoob tab")
    assert_eq(qt_joined:find(_("Synced"), 1, true) ~= nil, true, "Quotes page shows Synced badge")

    local q2_bb = makeFakeBB()
    local q2_hub = SkoobHub:new({
        connected = true,
        active_tab = "queue",
        outbox = { { type = "quote_create", title = "Dom Casmurro", text = "Capitu..." } },
        pending_count = 1,
    })
    q2_hub:init()
    q2_hub:paintTo(q2_bb, 0, 0)
    local q2_texts = {}
    for _i, op in ipairs(q2_bb._ops) do
        if op.op == "text" and op.text ~= nil then q2_texts[#q2_texts + 1] = tostring(op.text) end
    end
    assert_eq(table.concat(q2_texts, "\n"):find("Capitu...", 1, true) ~= nil, true, "Queue renders quote_create entry")
end)()

-- Regression suite (v2.9.0 full audit fixes)
;(function()
    local Quotes = require("skoob_quotes")
    local Stats = require("skoob_stats")
    local Metadata = require("skoob_metadata")
    local Canvas = require("skoob_canvas")
    -- 1. Account switch clears stale account data in Settings:setTokens
    local s = makeMemSettings()
    s:setTokens("tokA", "refA", "1")
    s:setUser({ id = "1", name = "Alice", username = "alice" })
    s:setLink("dg1", { edition_id = 10, title = "Livro A", quote_map = { abc = { feed_id = "f1" } } })
    s:setOutbox({ { type = "status", digest = "dg1", edition_id = 10, status = "reading" } })
    s:setStatsCache({ year = 2026, pages_read = "100" })
    s:setTokens("tokB", "refB", "2")
    assert_eq(s:user().id, "2", "setTokens updates user id")
    assert_eq(s:user().name, nil, "setTokens clears previous account name")
    assert_eq(s:getLink("dg1"), nil, "setTokens clears previous account links")
    assert_eq(#s:outbox(), 0, "setTokens clears previous account outbox")
    assert_eq(s:statsCache(), nil, "setTokens clears previous account stats cache")

    -- Same account keeps links and outbox
    s:setLink("dg2", { edition_id = 20, title = "Livro B" })
    s:setOutbox({ { type = "status", digest = "dg2", edition_id = 20, status = "reading" } })
    s:setTokens("tokB2", "refB2", "2")
    assert_eq(s:getLink("dg2") ~= nil, true, "same account keeps links")
    assert_eq(#s:outbox(), 1, "same account keeps outbox")

    -- setLink(digest, nil) prunes outbox entries for that digest
    s:setLink("dg2", nil)
    assert_eq(#s:outbox(), 0, "unlinking removes pending outbox ops for that digest")

    -- Numeric validation & backward clock guard
    s:set("sync_interval_minutes", -5)
    assert_eq(s:syncIntervalMinutes(), 15, "negative sync_interval_minutes falls back to default")
    s:set("pages_before_push", 0)
    assert_eq(s:pagesBeforePush(), 20, "zero pages_before_push falls back to default")
    s:set("unreachable_until", 5000)
    assert_eq(s:isUnreachable(100), false, "backward clock jump clears unreachable backoff")

    -- 2. Jwt rejects invalid padding
    assert_eq(Jwt._base64UrlDecode("AA=A"), nil, "Jwt rejects '=' in c3 when c4 ~= '='")

    -- 3. Api: captive portal HTML, LEAVING_TIMEOUT backoff, refreshToken 403 & lock release
    local valid_tok = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJleHAiOjk5OTk5OTk5OTl9.sig"
    local expired_tok = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJleHAiOjEwMDB9.sig"
    local api_s = makeMemSettings()
    api_s:set("base_url", "https://api.example/")
    api_s:setTokens(valid_tok, valid_tok, "42")
    local auth_expired_calls = 0
    local api_mode = "html"
    local test_api = Api:new(api_s, function() auth_expired_calls = auth_expired_calls + 1 end, {
        now = function() return 2000 end,
        http_request = function(req)
            if api_mode == "html" then
                req.sink("<!DOCTYPE html><html>Login WiFi</html>")
                return 1, 200, { ["Content-Type"] = "text/html; charset=utf-8" }
            elseif api_mode == "timeout" then
                return nil, "timeout"
            elseif api_mode == "refresh_403" then
                return 1, 403, {}
            elseif api_mode == "refresh_bool" then
                req.sink("true")
                return 1, 200, {}
            elseif api_mode == "refresh_expired" then
                req.sink('{"token":"' .. expired_tok .. '","refresh_token":"bad","id":"42"}')
                return 1, 200, {}
            elseif api_mode == "redirect1" then
                if req.url:find("first", 1, true) then
                    return 1, 302, { Location = "https://app.skoob.com.br/second" }
                end
                return 1, 302, { Location = "skoob://request-auth/TOK1234567890ABCDEF" }
            end
            return 1, 200, {}
        end,
    })
    local cp_data, cp_st, cp_err = test_api:setBookStatus(1, "read")
    assert_eq(cp_data, nil, "captive portal HTML is not accepted as write success")
    assert_eq(cp_err, "captive_portal", "captive portal error reported")
    assert_eq(cp_st, nil, "captive portal returns retryable nil status")

    api_mode = "timeout"
    test_api:rawRequest("POST", "v1/book/history", {}, nil, valid_tok, Api.LEAVING_TIMEOUT)
    assert_eq(api_s:isUnreachable(2000), false, "LEAVING_TIMEOUT does not arm 120s backoff")

    api_mode = "refresh_403"
    local r403_d, r403_s = test_api:refreshToken()
    assert_eq(r403_d, nil, "refresh 403 fails")
    assert_eq(r403_s, 401, "refresh 403 normalizes status to 401 for Sync")
    assert_eq(auth_expired_calls, 1, "refresh 403 triggers onAuthFailed")

    local prev_json = package.loaded["json"]
    package.loaded["json"] = {
        decode = function(str)
            if str == "true" then return true end
            if str == '{"token":"' .. expired_tok .. '","refresh_token":"bad","id":"42"}' then
                return { token = expired_tok, refresh_token = "bad", id = "42" }
            end
            return prev_json.decode(str)
        end,
        encode = prev_json.encode,
    }
    -- Reload api's json? It captured json module table ref; test directly with non-table via nil/invalid token path
    package.loaded["json"] = prev_json

    api_mode = "redirect1"
    local r_tok, r_err = test_api:resolveEmailToken("https://url1043.skoob.com.br/first")
    assert_eq(r_tok, "TOK1234567890ABCDEF", "resolveEmailToken follows multi-hop *.skoob.com.br redirects")
    assert_eq(r_err, nil, "resolveEmailToken succeeds cleanly")

    -- 4. Sync queue reordering, mergeReadingDates, poison pill, pending_delete, flush append safety
    local sy_s = makeMemSettings()
    local call_log = {}
    local sy_api = {
        setBookStatus = function(_self, eid, st)
            call_log[#call_log + 1] = "status:" .. tostring(st)
            return {}, 200
        end,
        postHistory = function(_self, _eid, _t, _v)
            call_log[#call_log + 1] = "post"
            return nil, 404
        end,
        setBookRating = function(_self, _eid, r)
            call_log[#call_log + 1] = "rating:" .. tostring(r)
            return {}, 200
        end,
        getReadingDates = function()
            return { { id = "d1", started_at = "2026-01-01", finished_at = "2026-01-10" } }, 200
        end,
        setReadingDates = function(_self, _eid, payload)
            call_log[#call_log + 1] = "put_dates:" .. tostring(#payload)
            return {}, 200
        end,
        createBookQuote = function() return nil, 400 end,
        deleteBookQuote = function() return {}, 200 end,
    }
    local sy = Sync:new(sy_api, sy_s, function() return 1798156800 end, function() return "2026-12-25" end)
    sy_s:setLink("d_rr", { edition_id = 77, title = "Reread Book", status = "rereading" })

    -- 404 on postHistory must NOT downgrade rereading to reading
    sy:pushProgress("d_rr", 0.5)
    assert_eq(sy_s:getLink("d_rr").status, "rereading", "404 never downgrades rereading to reading")

    -- queueOp drops old reading_dates when queuing status=rereading
    sy_s:setOutbox({})
    sy:queueOp({ type = "reading_dates", digest = "d_rr", edition_id = 77, mode = "sync", finished_at = "2025-01-10" })
    sy:queueOp({ type = "status", digest = "d_rr", edition_id = 77, status = "rereading" })
    assert_eq(#sy_s:outbox(), 1, "old sync reading_dates dropped when rereading queued")
    assert_eq(sy_s:outbox()[1].type, "status", "only rereading status remains")

    -- mergeReadingDates overwrite with started_at > finished_at and finished_at=nil clears finished_at
    local m_inv = Sync.mergeReadingDates(
        { { id = "1", started_at = "2025-01-01", finished_at = "2025-01-10" } },
        { started_at = "2025-05-01", finished_at = nil },
        { mode = "sync", overwrite_existing = true, today = "2026-12-25" }
    )
    assert_eq(m_inv.entries[1].started_at, "2025-05-01", "overwrite keeps new start date")
    assert_eq(m_inv.entries[1].finished_at, nil, "overwrite clears older finished_at to avoid inverted dates")

    -- sendReadingDates accepts raw JSON array
    call_log = {}
    local rd_res = sy:syncReadingDates("d_rr", { started_at = "2026-12-20" }, { mode = "append" })
    assert_eq(rd_res.state, "sent", "sendReadingDates handles raw array response")
    assert_eq(call_log[1], "put_dates:2", "raw array entry preserved on append")

    -- poison pill unsupported reading_dates is dropped instead of stalling queue
    local no_rd_sync = Sync:new({
        setBookStatus = function() return {}, 200 end,
    }, sy_s)
    sy_s:setOutbox({
        { type = "reading_dates", digest = "d_rr", edition_id = 77, mode = "sync", started_at = "2026-12-01" },
        { type = "status", digest = "d_rr", edition_id = 77, status = "reading" },
    })
    local pf_res = no_rd_sync:flushOutbox()
    assert_eq(pf_res.dropped, 1, "unsupported reading_dates dropped, not poison pill")
    assert_eq(pf_res.sent, 1, "item behind dropped op still sent")
    assert_eq(pf_res.remaining, 0, "queue drains completely")

    -- offline delete of remote quote keeps pending_delete entry so autoSyncQuotes won't recreate
    sy_s:setLink("d_q2", { edition_id = 88, title = "Q Book", quote_map = {} })
    local qkey = Quotes.hashText("Frase remota")
    sy:recordQuoteSynced("d_q2", qkey, "feed-99", "Frase remota", "#0372C6", false)
    sy:deleteQuote("d_q2", 88, "feed-99", qkey, { offline = true })
    local qmap_entry = sy_s:getLink("d_q2").quote_map[qkey]
    assert_eq(qmap_entry ~= nil, true, "offline remote delete keeps quote_map guard")
    assert_eq(qmap_entry.pending_delete, true, "offline remote delete sets pending_delete")
    local ann_pd = Quotes.annotateLocalHighlights({ { key = qkey, text = "Frase remota", color = "#0372C6" } }, sy_s:getLink("d_q2").quote_map, {})
    assert_eq(ann_pd[1].synced, false, "pending_delete highlight not marked synced")
    assert_eq(ann_pd[1].pending, true, "pending_delete highlight marked pending")

    -- dropped quote_create clears pending quote_map entry
    local qc_key = Quotes.hashText("Quote 400")
    sy:recordQuoteSynced("d_q2", qc_key, nil, "Quote 400", "#0372C6", true)
    sy_s:setOutbox({ { type = "quote_create", digest = "d_q2", edition_id = 88, quote_key = qc_key, quote_title = "Quote 400", color = "#0372C6" } })
    local qf = sy:flushOutbox()
    assert_eq(qf.dropped, 1, "400 quote_create dropped")
    assert_eq(sy_s:getLink("d_q2").quote_map[qc_key], nil, "dropped quote_create cleared from quote_map")

    -- flushOutbox preserves ops appended mid-flush
    local mid_s = makeMemSettings()
    local mid_sync = Sync:new({
        setBookStatus = function()
            local q = mid_s:outbox()
            q[#q + 1] = { type = "rating", digest = "dm", edition_id = 99, rating = 5 }
            mid_s:setOutbox(q)
            return {}, 200
        end,
    }, mid_s)
    mid_s:setOutbox({ { type = "status", digest = "dm", edition_id = 99, status = "reading" } })
    local mf = mid_sync:flushOutbox()
    assert_eq(mf.sent, 1, "flushOutbox sent initial op")
    assert_eq(mf.remaining, 1, "flushOutbox preserved op queued during flush")

    -- 5. Stats.parseDate rejects invalid seconds / offset / tz suffix
    assert_eq(Stats.parseDate("2026-12-01T10:00:60Z"), nil, "parseDate rejects second 60")
    assert_eq(Stats.parseDate("2026-12-01T10:00:00+99:00"), nil, "parseDate rejects offset +99:00")
    assert_eq(Stats.parseDate("2026-12-01T10:00:00FOO"), nil, "parseDate rejects unknown tz suffix")

    -- 6. Quotes: feed_id, non-table filterUserQuotes, sparse arrays, dedup after page sort
    local rq = Quotes.normalizeRemoteQuote({ feed_id = "f-123", edition_id = 5, title = "Olá", user = { id = 42 } })
    assert_eq(rq.id, "f-123", "normalizeRemoteQuote accepts feed_id")
    local filtered = Quotes.filterUserQuotes({ "bad", 123, { id = "a", title = "T", user_id = 42 } }, { id = "42" })
    assert_eq(#filtered, 1, "filterUserQuotes ignores non-tables and normalizes numeric user_id")
    local sparse = { [1] = { text = "Dup", pageno = 10 }, [3] = { text = "Dup", pageno = 2 } }
    local ext = Quotes.extractLocalHighlights({ annotations = sparse })
    assert_eq(#ext, 1, "extractLocalHighlights handles sparse array and dedups")
    assert_eq(ext[1].pageno, 2, "extractLocalHighlights keeps earliest page after sort")

    -- 7. Metadata: doc_props preserved, non-managed custom_props preserved, stripHtml &amp;
    assert_eq(Metadata.stripHtml("<p>A</p><p>B &amp;lt; C</p>"), "A\nB &lt; C", "Metadata.stripHtml separates paragraphs and avoids double unescape")
    local mfiles = {}
    local saved_meta = {}
    local fake_ds_mod = {
        getSidecarDir = function(_self, p) return p .. ".sdr" end,
        findCustomMetadataFile = function(_self, p)
            local mp = p .. ".sdr/custom_metadata.lua"
            return mfiles[mp] and mp or nil
        end,
        findCustomCoverFile = function() return nil end,
        openSettingsFile = function(mp)
            saved_meta[mp] = saved_meta[mp] or { custom_props = { series = "Trilogia", series_index = 1 } }
            return {
                data = saved_meta[mp],
                readSetting = function(_self, k) return saved_meta[mp][k] end,
                saveSetting = function(_self, k, v) saved_meta[mp][k] = v end,
                flushCustomMetadata = function() mfiles[mp] = "ok"; return true end,
            }
        end,
    }
    local m_apply = Metadata.apply({
        doc_path = "/books/meta.epub",
        digest = "dg_m",
        book = { edition_id = 7, title = "Novo Título" },
        ui = { document = { file = "/books/meta.epub", getProps = function() return { title = "Orig", display_title = "Orig" } end }, doc_props = {} },
        deps = {
            ensure_dir = function() return true end,
            file_exists = function() return false end,
            read_file = function() return nil end,
            write_file = function() return true end,
            remove_file = function() return true end,
            doc_settings_mod = fake_ds_mod,
            backup_dir = "/tmp/bak",
        },
    })
    assert_eq(m_apply.ok, true, "Metadata.apply succeeds")
    assert_eq(saved_meta["/books/meta.epub.sdr/custom_metadata.lua"].custom_props.series, "Trilogia", "Metadata.apply preserves user series")
    assert_eq(saved_meta["/books/meta.epub.sdr/custom_metadata.lua"].doc_props.title, "Orig", "Metadata.apply saves doc_props")
    assert_eq(saved_meta["/books/meta.epub.sdr/custom_metadata.lua"].doc_props.display_title, nil, "Metadata.apply strips display_title from doc_props")

    -- 8. Covers URL validation & ZLib empty title / ISBN strictness
    local Covers = require("skoob_covers")
    assert_eq(Covers.isAllowedUrl("https://"), false, "Covers rejects empty host")
    assert_eq(Covers.isAllowedUrl("https://example.com/a b.jpg"), false, "Covers rejects spaces in URL")
    assert_eq(Covers.isAllowedUrl("https://example.com/cover.jpg"), true, "Covers accepts valid URL")

    local ZLib = require("skoob_zlibrary")
    local zq = ZLib.buildQueries({ title = "Duna", authors = { "Frank Herbert" } }, { title = "", isbn10 = "123456X890" })
    assert_eq(zq[1], "Duna Frank Herbert", "ZLib skips empty details.title and invalid ISBN and reads authors table")

    -- 9. I18n pt fallback
    I18n.setLanguage("pt")
    assert_eq(I18n._("Bookshelf"), "Estante", "I18n 'pt' loads pt_BR catalog")
    I18n.setLanguage("pt_BR")

    -- 10. Canvas UTF-8 & Hub switchTab callback isolation & non-numeric rating
    assert_eq(Canvas.utf8Sub("Épico", 2), "Ép", "Canvas.utf8Sub keeps accented UTF-8 chars")
    assert_eq(Canvas.utf8First("Água"), "Á", "Canvas.utf8First keeps accented first char")
    assert_eq(Canvas.ellipsize("abc", 0, Theme.face("body")), "", "Canvas.ellipsize returns empty for max_w <= 0")

    local cb_hub = SkoobHub:new({
        connected = true,
        page_stack = {
            { name = "book_detail", data = { book = { edition_id = 1 } }, callbacks = { on_detail_status = function() end } },
        },
    })
    assert_eq(cb_hub.on_detail_status ~= nil, true, "detail callback attached")
    cb_hub:switchTab("profile")
    assert_eq(cb_hub.on_detail_status, nil, "switchTab clears stale on_detail_* callbacks")
    assert_eq(cb_hub.return_to_reader, false, "switchTab resets return_to_reader")

    cb_hub:update({ active_tab = "shelf", shelf = { filter = "read", view_mode = "grid", page = 1, items = {}, error = "boom" } })
    assert_eq(cb_hub._load_more_requested_page, nil, "shelf error clears _load_more_requested_page")

    local rn_bb = makeFakeBB()
    local rn_hub = SkoobHub:new({
        connected = true,
        active_tab = "shelf",
        shelf = { filter = "reading", view_mode = "list", items = { { edition_id = 1, title = "X", rating = "N/A" } }, page = 1, total_pages = 1 },
    })
    rn_hub:paintTo(rn_bb, 0, 0)

    local sp = SkoobPopup:new({
        connected = true,
        link = { edition_id = 1, title = "X", rating = "", synced_at = "invalid" },
        percent = 0.5,
    })
    sp:paintTo(makeFakeBB(), 0, 0)
    assert_eq(true, true, "SkoobPopup and drawShelf tolerate non-numeric rating and string synced_at")

    -- 11. Real production API schema regressions
    local prod_props = Metadata.buildCustomProps(
        { title = "Livro Prod" },
        {
            title = "Livro Prod",
            authors = { count = 1, title = "Sobre o autor", items = { { id = 1, name = "Liev Tolstói" } } },
            genres = { title = "Gêneros", items = { { id = 10, name = "Clássico" }, { id = 11, name = "Ficção" } } },
            about = {
                description = "<p>Sinopse real.</p>",
                items = {
                    { type = "publisher", label = "Ciranda Cultural" },
                    { type = "year", label = "2021" },
                    { type = "reading_time", label = "11h 12m" },
                },
            },
        },
        {}
    )
    assert_eq(prod_props.authors, "Liev Tolstói", "Metadata extracts authors from wrapper {items=...}")
    assert_eq(prod_props.keywords, "Clássico\nFicção", "Metadata extracts genres from wrapper {items=...}")
    assert_eq(prod_props.year, "2021", "Metadata extracts year from details.about.items[{type='year'}]")

    local zq_prod = ZLib.buildQueries(
        { title = "Contos" },
        { title = "Contos", authors = { count = 1, items = { { id = 1, name = "Liev Tolstói" } } } }
    )
    assert_eq(zq_prod[1], "Contos Liev Tolstói", "ZLib extracts author from wrapper {items=...}")

    local prod_bb = makeFakeBB()
    local prod_hub = SkoobHub:new({
        connected = true,
        page_stack = {
            {
                name = "book_detail",
                data = {
                    book = { edition_id = 11756282, title = "Contos" },
                    details = {
                        title = "Contos",
                        authors = { count = 1, items = { { id = 1, name = "Liev Tolstói" } } },
                        pages = 336,
                        about = {
                            description = "Sinopse.",
                            items = {
                                { type = "year", label = "2021" },
                                { type = "reading_time", label = "11h 12m" },
                            },
                        },
                    },
                    options = {},
                    history = {
                        {
                            type = "history",
                            time_since_posted = "11/12/2026",
                            history = { pages_count = "352 de 352", progress = 100 },
                            text = "Finalizado",
                        },
                    },
                },
            },
        },
    })
    prod_hub:paintTo(prod_bb, 0, 0)
    local prod_texts = {}
    for _i, op in ipairs(prod_bb._ops) do
        if op.op == "text" and op.text ~= nil then
            prod_texts[#prod_texts + 1] = tostring(op.text)
        end
    end
    local prod_joined = table.concat(prod_texts, "\n")
    assert_eq(prod_joined:find("Tempo de leitura: 11h 12m", 1, true) ~= nil, true, "book detail reads reading_time from real about.items schema")
    assert_eq(prod_joined:find("2021", 1, true) ~= nil, true, "book detail reads year from real about.items schema")
    assert_eq(prod_joined:find("Liev Tolstói", 1, true) ~= nil, true, "book detail reads author from real authors.items schema")
    assert_eq(prod_joined:find("11/12/2026 • 352 de 352", 1, true) ~= nil, true, "book detail renders history time_since_posted when date is absent")

    -- 12. Dynamic i18n lookup after I18n.setLanguage() + compact empty-text history cards
    I18n.setLanguage("pt_BR")
    local i18n_bb = makeFakeBB()
    local i18n_hub = SkoobHub:new({
        connected = true,
        active_tab = "shelf",
        shelf = { filter = "read", view_mode = "grid", items = {}, page = 1, total_pages = 1 },
    })
    i18n_hub:paintTo(i18n_bb, 0, 0)
    local i18n_texts = {}
    for _i, op in ipairs(i18n_bb._ops) do
        if op.op == "text" and op.text ~= nil then
            i18n_texts[#i18n_texts + 1] = tostring(op.text)
        end
    end
    local i18n_joined = table.concat(i18n_texts, "\n")
    assert_eq(i18n_joined:find("Lidos", 1, true) ~= nil, true, "shelf filter translates 'read' dynamically to 'Lidos'")
    assert_eq(i18n_joined:find("Estante", 1, true) ~= nil, true, "navbar translates 'Shelf' dynamically to 'Estante'")
    assert_eq(i18n_joined:find("Perfil", 1, true) ~= nil, true, "navbar translates 'Profile' dynamically to 'Perfil'")
    assert_eq(i18n_joined:find("Fila", 1, true) ~= nil, true, "navbar translates 'Queue' dynamically to 'Queue' -> 'Fila'")
    assert_eq(Quotes.colorLabel("#0372C6"), "Azul", "Quotes.colorLabel translates dynamically")

    -- 13. Real production quote schema uses user.is_my_profile without user.id/username
    local real_quote_resp = {
        total_items = 2,
        total_pages = 1,
        items = {
            {
                id = "q_mine",
                title = "Seis palmos bastam.",
                text = "Nota p. 48",
                color = "#0372C6",
                type = "quote",
                book = {},
                user = { is_my_profile = true, name = "Leitor Teste", photo_filename = "https://example.com/a.jpg" },
            },
            {
                id = "q_other",
                title = "Outra citação.",
                text = "",
                color = "#D19C00",
                type = "quote",
                book = {},
                user = { is_my_profile = false, name = "Outro", photo_filename = "" },
            },
        },
    }
    local rq_norm = Quotes.extractRemoteQuotes(real_quote_resp)
    local rq_mine = Quotes.filterUserQuotes(rq_norm, { id = "999", username = "leitor" })
    assert_eq(#rq_mine, 1, "filterUserQuotes keeps real API quote with user.is_my_profile=true")
    assert_eq(rq_mine[1] and rq_mine[1].id, "q_mine", "filterUserQuotes excludes user.is_my_profile=false")
    assert_eq(rq_mine[1] and rq_mine[1].description, "Nota p. 48", "normalizeRemoteQuote reads item.text as description")
    local rq_match = Quotes.findMatchingQuote(rq_norm, "Seis palmos bastam.", { id = "999", username = "leitor" })
    assert_eq(rq_match and rq_match.id, "q_mine", "findMatchingQuote matches real API quote via is_my_profile")
end)()

print("ALL SKOOB TESTS PASSED")
