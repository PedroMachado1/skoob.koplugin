local json = require("json")

local Jwt = {}

local B64_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64_MAP = {}
for i = 1, #B64_CHARS do
    B64_MAP[B64_CHARS:sub(i, i)] = i - 1
end

local DEFAULT_REFRESH_MARGIN_SECONDS = 3600

local function base64UrlDecode(input)
    if type(input) ~= "string" or input == "" then
        return nil
    end

    local normalized = input:gsub("-", "+"):gsub("_", "/")
    local rem = #normalized % 4
    if rem == 2 then
        normalized = normalized .. "=="
    elseif rem == 3 then
        normalized = normalized .. "="
    elseif rem == 1 then
        return nil
    end

    local out = {}
    for i = 1, #normalized, 4 do
        local c1 = normalized:sub(i, i)
        local c2 = normalized:sub(i + 1, i + 1)
        local c3 = normalized:sub(i + 2, i + 2)
        local c4 = normalized:sub(i + 3, i + 3)

        local v1 = B64_MAP[c1]
        local v2 = B64_MAP[c2]
        local v3 = (c3 == "=") and 0 or B64_MAP[c3]
        local v4 = (c4 == "=") and 0 or B64_MAP[c4]

        if v1 == nil or v2 == nil or v3 == nil or v4 == nil then
            return nil
        end
        if c3 == "=" and c4 ~= "=" then
            return nil
        end

        local n = v1 * 262144 + v2 * 4096 + v3 * 64 + v4
        local b1 = math.floor(n / 65536) % 256
        local b2 = math.floor(n / 256) % 256
        local b3 = n % 256

        out[#out + 1] = string.char(b1)
        if c3 ~= "=" then
            out[#out + 1] = string.char(b2)
        end
        if c4 ~= "=" then
            out[#out + 1] = string.char(b3)
        end
    end

    return table.concat(out)
end

local function decodeJsonPart(part)
    local raw = base64UrlDecode(part)
    if raw == nil or raw == "" then
        return nil
    end

    local ok, decoded = pcall(json.decode, raw)
    if not ok or type(decoded) ~= "table" then
        return nil
    end

    return decoded
end

function Jwt.parse(token)
    if type(token) ~= "string" or token == "" then
        return nil, nil
    end

    local p1, p2, p3 = token:match("^([^.]+)%.([^.]+)%.([^.]*)$")
    if p1 == nil or p2 == nil or p3 == nil then
        return nil, nil
    end

    local header = decodeJsonPart(p1)
    local payload = decodeJsonPart(p2)
    if header == nil or payload == nil then
        return nil, nil
    end

    return header, payload
end

function Jwt.isValid(token)
    local header, payload = Jwt.parse(token)
    if header == nil or payload == nil then
        return false
    end

    local alg = header.alg
    local exp = tonumber(payload.exp) or 0
    if type(alg) ~= "string" or alg == "" or alg:lower() == "none" then
        return false
    end

    return exp > 0
end

function Jwt.needsRefresh(token, now, margin_seconds)
    local header, payload = Jwt.parse(token)
    if header == nil or payload == nil then
        return true
    end

    local alg = header.alg
    local exp = tonumber(payload.exp) or 0
    if type(alg) ~= "string" or alg == "" or alg:lower() == "none" or exp <= 0 then
        return true
    end

    local margin = margin_seconds or DEFAULT_REFRESH_MARGIN_SECONDS
    local current = now or os.time()

    return (exp - current) <= margin
end

Jwt.DEFAULT_REFRESH_MARGIN_SECONDS = DEFAULT_REFRESH_MARGIN_SECONDS
Jwt._base64UrlDecode = base64UrlDecode

return Jwt
