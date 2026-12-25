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
    if type(path) ~= "string" or path == "" then
        return false
    end
    path = path:gsub("/+$", "")
    if path == "" then
        return false
    end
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

local function isValidImageFile(path)
    local fh = io.open(path, "rb")
    if fh == nil then
        return false
    end
    local head = fh:read(12)
    fh:close()
    if type(head) ~= "string" or #head < 4 then
        return false
    end
    if head:sub(1, 3) == "\255\216\255" then
        return true -- JPEG
    end
    if head:sub(1, 8) == "\137PNG\r\n\26\n" then
        return true -- PNG
    end
    if head:sub(1, 4) == "GIF8" then
        return true -- GIF
    end
    if #head >= 12 and head:sub(1, 4) == "RIFF" and head:sub(9, 12) == "WEBP" then
        return true -- WebP
    end
    return false
end

local function findHeader(headers, name)
    if type(headers) ~= "table" then
        return nil
    end
    local target = name:lower()
    for k, v in pairs(headers) do
        if type(k) == "string" and k:lower() == target and type(v) == "string" and v ~= "" then
            return v
        end
    end
    return nil
end

local function fileExists(path)
    if type(path) ~= "string" or path == "" then
        return false
    end
    local size = lfs.attributes(path, "size")
    return type(size) == "number" and size > 0
end

function Covers.isAllowedUrl(cover_url)
    if type(cover_url) ~= "string" or cover_url == "" then
        return false
    end
    if cover_url:find("%s") ~= nil then
        return false
    end
    local parsed = url.parse(cover_url)
    return parsed ~= nil
        and (parsed.scheme == "https" or parsed.scheme == "http")
        and type(parsed.host) == "string"
        and parsed.host ~= ""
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

function Covers:downloadAvatar(user_id, photo_url, force_retry)
    if not Covers.isAllowedUrl(photo_url) then
        return nil
    end
    local dest = self:avatarPath(user_id)
    if dest == nil then
        return nil
    end
    return self:downloadTo(dest, photo_url, "avatar_" .. tostring(user_id), force_retry)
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
    local av = self:avatarPath(edition_id)
    if av ~= nil then
        self.failed[av] = nil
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
    local sink = (type(socketutil.file_sink) == "function") and socketutil.file_sink(file) or ltn12.sink.file(file)
    local ok, result, code, resp_headers = pcall(requester, {
        url = cover_url,
        method = "GET",
        headers = {
            ["user-agent"] = USER_AGENT,
            ["accept"] = "image/*",
        },
        sink = sink,
    })
    socketutil:reset_timeout()

    local ok_close = true
    if io.type(file) == "file" then
        ok_close = file:close() == true
    end

    local status = tonumber(code)
    local ct = findHeader(resp_headers, "content-type")
    local bad_ct = ct ~= nil and ct:lower():find("^image/") == nil
    local cl = tonumber(findHeader(resp_headers, "content-length"))
    local size = lfs.attributes(tmp, "size")
    local truncated = cl ~= nil and cl > 0 and (type(size) ~= "number" or size < cl)

    if not ok or not ok_close or result == nil or status == nil or status < 200 or status > 299
        or bad_ct or truncated or not fileExists(tmp) or not isValidImageFile(tmp) then
        os.remove(tmp)
        self.failed[dest] = true
        logger.warn("Skoob: falha ao baixar imagem", tostring(log_id), tostring(code), tostring(ct))
        return nil
    end

    if os.rename(tmp, dest) then
        return dest
    end
    local bak = dest .. ".bak"
    os.remove(bak)
    local moved_old = os.rename(dest, bak)
    if os.rename(tmp, dest) then
        if moved_old then
            os.remove(bak)
        end
        return dest
    end
    if moved_old then
        os.rename(bak, dest)
    end
    os.remove(tmp)
    logger.warn("Skoob: falha ao mover imagem baixada", tostring(log_id))
    return nil
end

return Covers
