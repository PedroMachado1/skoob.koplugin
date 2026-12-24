local DataStorage = require("datastorage")
local http = require("socket.http")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local ltn12 = require("ltn12")
local socketutil = require("socketutil")
local url = require("socket.url")

local Covers = {}
Covers.__index = Covers

local BLOCK_TIMEOUT = 4
local TOTAL_TIMEOUT = 8
local USER_AGENT = "Skoob/5.7.1 (com.gaudium.skoob; build:5800547; Android:32) KOReader"

local function ensureDir(path)
    local mode = lfs.attributes(path, "mode")
    if mode == "directory" then
        return true
    end
    local parent = path:match("^(.*)/[^/]+$")
    if parent and parent ~= "" and parent ~= path then
        ensureDir(parent)
    end
    return lfs.mkdir(path) == true
end

local function fileExists(path)
    if type(path) ~= "string" or path == "" then
        return false
    end
    local size = lfs.attributes(path, "size")
    return type(size) == "number" and size > 0
end

function Covers.isAllowedUrl(cover_url)
    return type(cover_url) == "string" and (cover_url:match("^https://") ~= nil or cover_url:match("^http://") ~= nil)
end

function Covers.sanitizeId(edition_id)
    local raw = tostring(edition_id or ""):gsub("[^%w_-]", "")
    if raw == "" then
        return nil
    end
    return raw
end

function Covers:new(cache_dir)
    return setmetatable({
        cache_dir = cache_dir or (DataStorage:getDataDir() .. "/cache/skoob_covers"),
        failed = {},
    }, self)
end

function Covers:pathFor(edition_id)
    local safe = Covers.sanitizeId(edition_id)
    if safe == nil then
        return nil
    end
    return self.cache_dir .. "/" .. safe .. ".jpg"
end

function Covers:cachedPath(edition_id)
    local path = self:pathFor(edition_id)
    if path ~= nil and fileExists(path) then
        return path
    end
    return nil
end

function Covers:localCoverImage(ui)
    if ui == nil or ui.document == nil or type(ui.document.getCoverPageImage) ~= "function" then
        return nil
    end
    local ok, image = pcall(function()
        return ui.document:getCoverPageImage()
    end)
    if ok and image then
        return image
    end
    return nil
end

function Covers:avatarPath(user_id)
    local safe = Covers.sanitizeId(user_id)
    if safe == nil then
        return nil
    end
    return self.cache_dir .. "/avatar_" .. safe .. ".jpg"
end

function Covers:cachedAvatarPath(user_id)
    local path = self:avatarPath(user_id)
    if path ~= nil and fileExists(path) then
        return path
    end
    return nil
end

function Covers:downloadAvatar(user_id, photo_url)
    if not Covers.isAllowedUrl(photo_url) then
        return nil
    end
    local dest = self:avatarPath(user_id)
    if dest == nil then
        return nil
    end
    return self:downloadTo(dest, photo_url, "avatar_" .. tostring(user_id))
end

function Covers:clearFailed(edition_id)
    if edition_id == nil then
        self.failed = {}
        return
    end
    local path = self:pathFor(edition_id)
    if path ~= nil then
        self.failed[path] = nil
    end
end

function Covers:download(edition_id, cover_url, force_retry)
    if not Covers.isAllowedUrl(cover_url) then
        return nil
    end

    local dest = self:pathFor(edition_id)
    if dest == nil then
        return nil
    end
    return self:downloadTo(dest, cover_url, edition_id, force_retry)
end

function Covers:downloadTo(dest, cover_url, log_id, force_retry)
    if fileExists(dest) then
        return dest
    end
    if force_retry then
        self.failed[dest] = nil
    end
    if self.failed[dest] then
        return nil
    end

    if not ensureDir(self.cache_dir) then
        logger.warn("Skoob: não foi possível criar cache de capas em", self.cache_dir)
        return nil
    end

    local parsed = url.parse(cover_url)
    if not parsed then
        return nil
    end

    local tmp = dest .. ".part"
    local file = io.open(tmp, "wb")
    if file == nil then
        return nil
    end

    local requester = parsed.scheme == "https" and require("ssl.https").request or http.request
    socketutil:set_timeout(BLOCK_TIMEOUT, TOTAL_TIMEOUT)
    local ok, result, code = pcall(requester, {
        url = cover_url,
        method = "GET",
        headers = {
            ["user-agent"] = USER_AGENT,
            ["accept"] = "image/*",
        },
        sink = ltn12.sink.file(file),
    })
    socketutil:reset_timeout()

    local status = tonumber(code)
    if not ok or result == nil or status == nil or status < 200 or status > 299 or not fileExists(tmp) then
        os.remove(tmp)
        self.failed[dest] = true
        logger.warn("Skoob: falha ao baixar imagem", tostring(log_id), tostring(code))
        return nil
    end

    os.remove(dest)
    local renamed = os.rename(tmp, dest)
    if not renamed then
        os.remove(tmp)
        return nil
    end

    return dest
end

return Covers
