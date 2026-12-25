local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")

local Settings = {}
Settings.__index = Settings

local FILENAME = "skoob.lua"

local DEFAULT_BASE_URL = "https://prd-api.skoob.com.br/api/"
local DEFAULT_PROGRESS_MODE = "pages"
local DEFAULT_SYNC_INTERVAL_MINUTES = 15
local DEFAULT_PAGES_BEFORE_PUSH = 20
local DEFAULT_ZLIBRARY_MODE = "search"
local DEFAULT_METADATA_SYNC_MODE = "ask"
local DEFAULT_QUOTE_COLOR = "#0372C6"

local VALID_QUOTE_COLORS = {
    ["#0372C6"] = true,
    ["#D19C00"] = true,
    ["#D9005C"] = true,
    ["#6430F7"] = true,
    ["#CC5802"] = true,
    ["#00825D"] = true,
    ["#536471"] = true,
}

local function generateDeviceId()
    math.randomseed(os.time() + math.floor((os.clock() or 0) * 100000))
    local function hex(n)
        local t = {}
        for i = 1, n do
            t[i] = string.format("%x", math.random(0, 15))
        end
        return table.concat(t)
    end
    return hex(8) .. "-" .. hex(4) .. "-4" .. hex(3) .. "-a" .. hex(3) .. "-" .. hex(12)
end

function Settings:new(store)
    local instance = setmetatable({}, self)
    instance.store = store or LuaSettings:open(DataStorage:getSettingsDir() .. "/" .. FILENAME)
    return instance
end

function Settings:get(key, fallback)
    local value = self.store:readSetting(key)
    if value == nil then
        return fallback
    end
    return value
end

function Settings:set(key, value)
    self.store:saveSetting(key, value)
    self.store:flush()
end

function Settings:baseUrl()
    return self:get("base_url", DEFAULT_BASE_URL)
end

function Settings:deviceId()
    local id = self:get("device_id")
    if type(id) ~= "string" or id == "" then
        id = generateDeviceId()
        self:set("device_id", id)
    end
    return id
end

function Settings:accessToken()
    return self:get("access_token")
end

function Settings:refreshToken()
    return self:get("refresh_token")
end

function Settings:setTokens(access_token, refresh_token, user_id)
    self:set("access_token", access_token)
    if refresh_token ~= nil and refresh_token ~= "" then
        self:set("refresh_token", refresh_token)
    end
    if user_id ~= nil and user_id ~= "" then
        local user = self:get("user", {})
        user.id = tostring(user_id)
        self:set("user", user)
    end
end

function Settings:user()
    return self:get("user")
end

function Settings:setUser(user)
    self:set("user", user)
end

function Settings:isConnected()
    local access = self:accessToken()
    local refresh = self:refreshToken()
    return (type(access) == "string" and access ~= "") or (type(refresh) == "string" and refresh ~= "")
end

function Settings:disconnect()
    self:set("access_token", nil)
    self:set("refresh_token", nil)
    self:set("user", nil)
    self:set("stats_cache", nil)
    self:set("unreachable_until", nil)
    self:set("outbox", nil)
    self:set("links", nil)
    self:set("busy", nil)
    self:clearSavedLogin()
end

function Settings:savedLogin()
    local remember = self:get("remember_login", false) == true
    if not remember then
        return false, "", ""
    end
    local email = self:get("saved_email", "")
    local password = self:get("saved_password", "")
    if type(email) ~= "string" then email = "" end
    if type(password) ~= "string" then password = "" end
    return true, email, password
end

function Settings:setSavedLogin(email, password)
    self:set("remember_login", true)
    self:set("saved_email", email ~= "" and email or nil)
    self:set("saved_password", (type(password) == "string" and password ~= "") and password or nil)
end

function Settings:clearSavedLogin()
    self:set("remember_login", false)
    self:set("saved_email", nil)
    self:set("saved_password", nil)
end

function Settings:statsCache()
    local cache = self:get("stats_cache")
    if type(cache) ~= "table" then
        return nil
    end
    return cache
end

function Settings:setStatsCache(stats)
    self:set("stats_cache", stats)
end

function Settings:progressMode()
    local mode = self:get("progress_mode", DEFAULT_PROGRESS_MODE)
    if mode ~= "pages" and mode ~= "percentage" then
        return DEFAULT_PROGRESS_MODE
    end
    return mode
end

function Settings:setProgressMode(mode)
    if mode == "pages" or mode == "percentage" then
        self:set("progress_mode", mode)
    end
end

function Settings:isEnabled(key, fallback)
    return self:get(key, fallback) == true
end

function Settings:toggle(key, fallback)
    local next_value = not self:isEnabled(key, fallback)
    self:set(key, next_value)
    return next_value
end

function Settings:syncIntervalMinutes()
    return self:get("sync_interval_minutes", DEFAULT_SYNC_INTERVAL_MINUTES)
end

function Settings:setSyncIntervalMinutes(minutes)
    self:set("sync_interval_minutes", minutes)
end

function Settings:pagesBeforePush()
    return self:get("pages_before_push", DEFAULT_PAGES_BEFORE_PUSH)
end

function Settings:shelfView()
    local view = self:get("shelf_view", "grid")
    if view ~= "grid" and view ~= "list" then
        return "grid"
    end
    return view
end

function Settings:setShelfView(view)
    if view == "grid" or view == "list" then
        self:set("shelf_view", view)
    end
end

function Settings:zlibraryMode()
    local mode = self:get("zlibrary_mode", DEFAULT_ZLIBRARY_MODE)
    if mode ~= "search" and mode ~= "download" then
        return DEFAULT_ZLIBRARY_MODE
    end
    return mode
end

function Settings:setZlibraryMode(mode)
    if mode == "search" or mode == "download" then
        self:set("zlibrary_mode", mode)
    end
end

function Settings:metadataSyncMode()
    local mode = self:get("metadata_sync_mode", DEFAULT_METADATA_SYNC_MODE)
    if mode ~= "ask" and mode ~= "always" and mode ~= "never" then
        return DEFAULT_METADATA_SYNC_MODE
    end
    return mode
end

function Settings:setMetadataSyncMode(mode)
    if mode == "ask" or mode == "always" or mode == "never" then
        self:set("metadata_sync_mode", mode)
    end
end

function Settings:defaultQuoteColor()
    local color = self:get("default_quote_color", DEFAULT_QUOTE_COLOR)
    if type(color) == "string" and VALID_QUOTE_COLORS[color:upper()] then
        return color:upper()
    end
    return DEFAULT_QUOTE_COLOR
end

function Settings:setDefaultQuoteColor(color)
    if type(color) == "string" and VALID_QUOTE_COLORS[color:upper()] then
        self:set("default_quote_color", color:upper())
    end
end

function Settings:links()
    local links = self:get("links")
    if type(links) ~= "table" then
        return {}
    end
    return links
end

function Settings:getLink(digest)
    if type(digest) ~= "string" or digest == "" then
        return nil
    end
    return self:links()[digest]
end

function Settings:setLink(digest, link)
    if type(digest) ~= "string" or digest == "" then
        return
    end
    local links = self:links()
    links[digest] = link
    self:set("links", links)
end

function Settings:outbox()
    local queue = self:get("outbox")
    if type(queue) ~= "table" then
        return {}
    end
    return queue
end

function Settings:setOutbox(queue)
    self:set("outbox", queue or {})
end

function Settings:markUnreachable(seconds, now)
    local current = now or os.time()
    self:set("unreachable_until", current + seconds)
end

function Settings:clearUnreachable()
    if self:get("unreachable_until") ~= nil then
        self:set("unreachable_until", nil)
    end
end

function Settings:isUnreachable(now)
    local until_ts = tonumber(self:get("unreachable_until")) or 0
    if until_ts <= 0 then
        return false
    end
    return (now or os.time()) < until_ts
end

function Settings:markBusy(label)
    self:set("busy", { label = label, at = os.time() })
end

function Settings:clearBusy()
    if self:get("busy") ~= nil then
        self:set("busy", nil)
    end
end

function Settings:takeInterruption()
    local busy = self:get("busy")
    if busy ~= nil then
        self:set("busy", nil)
    end
    return busy
end

Settings.DEFAULT_BASE_URL = DEFAULT_BASE_URL
Settings.DEFAULT_PROGRESS_MODE = DEFAULT_PROGRESS_MODE
Settings.DEFAULT_SYNC_INTERVAL_MINUTES = DEFAULT_SYNC_INTERVAL_MINUTES
Settings.DEFAULT_PAGES_BEFORE_PUSH = DEFAULT_PAGES_BEFORE_PUSH
Settings.DEFAULT_ZLIBRARY_MODE = DEFAULT_ZLIBRARY_MODE
Settings.DEFAULT_METADATA_SYNC_MODE = DEFAULT_METADATA_SYNC_MODE
Settings.DEFAULT_QUOTE_COLOR = DEFAULT_QUOTE_COLOR

return Settings
