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

local function randomBytes(n)
    local fh = io.open("/dev/urandom", "rb")
    if fh ~= nil then
        local data = fh:read(n)
        fh:close()
        if type(data) == "string" and #data == n then
            return data
        end
    end
    return nil
end

local function generateDeviceId()
    local rnd = randomBytes(16)
    if rnd then
        local b = { rnd:byte(1, 16) }
        b[7] = (b[7] % 16) + 0x40
        b[9] = (b[9] % 64) + 0x80
        return string.format(
            "%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x",
            b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8],
            b[9], b[10], b[11], b[12], b[13], b[14], b[15], b[16]
        )
    end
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

function Settings:setRaw(key, value)
    self.store:saveSetting(key, value)
end

function Settings:flush()
    if type(self.store.flush) == "function" then
        self.store:flush()
    end
end

function Settings:clearAccountData()
    self:setRaw("user", nil)
    self:setRaw("stats_cache", nil)
    self:setRaw("unreachable_until", nil)
    self:setRaw("outbox", nil)
    self:setRaw("links", nil)
    self:setRaw("busy", nil)
    self:flush()
end

function Settings:setTokens(access_token, refresh_token, user_id)
    local raw_user = self:get("user")
    local user = type(raw_user) == "table" and raw_user or {}
    local prev_id = (user.id ~= nil and user.id ~= "") and tostring(user.id) or nil
    local next_id = (user_id ~= nil and user_id ~= "") and tostring(user_id) or nil

    if prev_id ~= nil and next_id ~= nil and prev_id ~= next_id then
        self:setRaw("stats_cache", nil)
        self:setRaw("unreachable_until", nil)
        self:setRaw("outbox", nil)
        self:setRaw("links", nil)
        self:setRaw("busy", nil)
        user = { id = next_id }
    elseif next_id ~= nil then
        user.id = next_id
    end

    self:setRaw("access_token", access_token)
    if refresh_token ~= nil and refresh_token ~= "" then
        self:setRaw("refresh_token", refresh_token)
    end
    if next_id ~= nil then
        self:setRaw("user", user)
    end
    self:flush()
end

function Settings:user()
    local u = self:get("user")
    if type(u) ~= "table" then
        return nil
    end
    return u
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
    self:setRaw("access_token", nil)
    self:setRaw("refresh_token", nil)
    self:setRaw("user", nil)
    self:setRaw("stats_cache", nil)
    self:setRaw("unreachable_until", nil)
    self:setRaw("outbox", nil)
    self:setRaw("links", nil)
    self:setRaw("busy", nil)
    self:setRaw("remember_login", false)
    self:setRaw("saved_email", nil)
    self:setRaw("saved_password", nil)
    self:flush()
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
    local n = tonumber(self:get("sync_interval_minutes", DEFAULT_SYNC_INTERVAL_MINUTES))
    if n == nil or n < 0 then
        return DEFAULT_SYNC_INTERVAL_MINUTES
    end
    return n
end

function Settings:setSyncIntervalMinutes(minutes)
    local n = tonumber(minutes)
    if n ~= nil and n >= 0 then
        self:set("sync_interval_minutes", n)
    end
end

function Settings:pagesBeforePush()
    local n = tonumber(self:get("pages_before_push", DEFAULT_PAGES_BEFORE_PUSH))
    if n == nil or n < 1 then
        return DEFAULT_PAGES_BEFORE_PUSH
    end
    return math.floor(n)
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
    if link == nil then
        local queue = self:outbox()
        if #queue > 0 then
            local filtered = {}
            for _i, entry in ipairs(queue) do
                if type(entry) == "table" and entry.digest ~= digest then
                    filtered[#filtered + 1] = entry
                end
            end
            if #filtered ~= #queue then
                self:set("outbox", filtered)
            end
        end
    end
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
    local current = now or os.time()
    if until_ts - current > 600 then
        self:clearUnreachable()
        return false
    end
    return current < until_ts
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
