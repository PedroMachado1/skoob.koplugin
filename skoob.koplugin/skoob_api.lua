local http = require("socket.http")
local json = require("json")
local logger = require("logger")
local ltn12 = require("ltn12")
local socketutil = require("socketutil")
local url = require("socket.url")

local Jwt = require("skoob_jwt")

local BLOCK_TIMEOUT = 8
local TOTAL_TIMEOUT = 20
local LEAVING_BLOCK_TIMEOUT = 1
local LEAVING_TOTAL_TIMEOUT = 2
local BACKOFF_SECONDS = 120
local USER_AGENT = "Skoob/5.7.1 (com.gaudium.skoob; build:5800547; Android:32) KOReader"

local Api = {}
Api.__index = Api
Api.LEAVING_TIMEOUT = { block = LEAVING_BLOCK_TIMEOUT, total = LEAVING_TOTAL_TIMEOUT }
Api.BACKOFF_SECONDS = BACKOFF_SECONDS

local function encodeQuery(query)
    local parts = {}
    for name, value in pairs(query) do
        if value ~= nil and value ~= "" then
            parts[#parts + 1] = url.escape(tostring(name)) .. "=" .. url.escape(tostring(value))
        end
    end
    table.sort(parts)
    return table.concat(parts, "&")
end

local function sanitize(value)
    if type(value) ~= "table" then
        return value
    end
    for key, item in pairs(value) do
        if type(item) == "function" then
            value[key] = nil
        elseif type(item) == "table" then
            sanitize(item)
        end
    end
    return value
end

function Api:new(settings, onAuthFailed, deps)
    deps = deps or {}
    return setmetatable({
        settings = settings,
        onAuthFailed = onAuthFailed,
        http_request = deps.http_request,
        now = deps.now or os.time,
        refreshing = false,
    }, self)
end

function Api:isConfigured()
    return self.settings:isConnected()
end

function Api:clearBackoff()
    self.settings:clearUnreachable()
end

function Api:performHttp(endpoint, method, headers, payload, timeout, options)
    local parsed = url.parse(endpoint)
    if not parsed then
        return nil, nil, "invalid_url"
    end

    local sink = {}
    local requester = self.http_request
    if requester == nil then
        requester = parsed.scheme == "https" and require("ssl.https").request or http.request
    end

    local block = timeout and timeout.block or BLOCK_TIMEOUT
    local total = timeout and timeout.total or TOTAL_TIMEOUT

    socketutil:set_timeout(block, total)
    local req = {
        url = endpoint,
        method = method,
        headers = headers,
        source = payload and ltn12.source.string(payload) or nil,
        sink = socketutil.table_sink(sink),
    }
    if options ~= nil and options.redirect ~= nil then
        req.redirect = options.redirect
    end
    local ok, result, code, resp_headers = pcall(requester, req)
    socketutil:reset_timeout()

    if not ok or result == nil then
        return nil, nil, tostring(code or result or "network_error")
    end

    return table.concat(sink), tonumber(code), nil, resp_headers
end

function Api:rawRequest(method, path, body, query, auth_token, timeout, options)
    if options == nil or options.respect_backoff ~= false then
        if self.settings:isUnreachable(self.now()) then
            logger.warn("Skoob: ignorando", method, path, "durante backoff de rede")
            return nil, nil, "unreachable"
        end
    end

    local base = self.settings:baseUrl()
    if base:sub(-1) ~= "/" then
        base = base .. "/"
    end
    local clean_path = path:gsub("^/", "")
    local endpoint = base .. clean_path

    if query then
        local encoded = encodeQuery(query)
        if encoded ~= "" then
            endpoint = endpoint .. "?" .. encoded
        end
    end

    local payload = body and json.encode(body) or nil
    local headers = {
        ["accept"] = "application/json",
        ["user-agent"] = USER_AGENT,
        ["x-device-id"] = self.settings:deviceId(),
    }

    if auth_token ~= nil and auth_token ~= "" then
        headers["authorization"] = "Bearer " .. auth_token
    end

    if payload then
        headers["content-type"] = "application/json"
        headers["content-length"] = tostring(#payload)
    end

    local label = method .. " " .. clean_path
    self.settings:markBusy(label)
    local content, status, net_err = self:performHttp(endpoint, method, headers, payload, timeout)
    self.settings:clearBusy()

    if net_err ~= nil then
        logger.warn("Skoob: falha de rede em", label, net_err)
        if options == nil or options.arms_backoff ~= false then
            self.settings:markUnreachable(BACKOFF_SECONDS, self.now())
        end
        return nil, nil, net_err
    end

    self.settings:clearUnreachable()

    if status == nil or status < 200 or status > 299 then
        logger.warn("Skoob:", label, "respondeu HTTP", tostring(status))
        local err_msg = nil
        if type(content) == "string" and content ~= "" then
            local ok, decoded = pcall(json.decode, content)
            if ok and type(decoded) == "table" then
                err_msg = decoded.message or decoded.error
            end
        end
        return nil, status, err_msg or ("http_" .. tostring(status))
    end

    if content == nil or content:match("^%s*$") then
        return {}, status, nil
    end

    if options ~= nil and options.expect_json == false then
        return { message = content }, status, nil
    end

    local ok, decoded = pcall(json.decode, content)
    if not ok then
        logger.warn("Skoob: JSON inválido em", label)
        return nil, status, "invalid_json"
    end

    return sanitize(decoded), status, nil
end

function Api:handleAuthFailure()
    if self.onAuthFailed ~= nil then
        self.onAuthFailed()
    end
end

function Api:refreshToken(timeout)
    if self.refreshing then
        return nil, 401, "refresh_in_progress"
    end

    local refresh = self.settings:refreshToken()
    if type(refresh) ~= "string" or refresh == "" or not Jwt.isValid(refresh) then
        self:handleAuthFailure()
        return nil, 401, "missing_or_invalid_refresh_token"
    end

    self.refreshing = true
    local data, status, err = self:rawRequest("GET", "v1/user/refresh-jwt", nil, nil, refresh, timeout, {
        arms_backoff = true,
        respect_backoff = false,
    })
    self.refreshing = false

    if data == nil then
        if status == 401 or status == 403 then
            self:handleAuthFailure()
        end
        return nil, status, err
    end

    local new_token = data.token
    local new_refresh = data.refresh_token or refresh
    if type(new_token) ~= "string" or new_token == "" or not Jwt.isValid(new_token) then
        self:handleAuthFailure()
        return nil, 401, "invalid_refreshed_token"
    end

    self.settings:setTokens(new_token, new_refresh, data.id)
    return data, status, nil
end

function Api:ensureValidToken(timeout)
    local access = self.settings:accessToken()
    if type(access) == "string" and access ~= "" and not Jwt.needsRefresh(access, self.now()) then
        return access, nil, nil
    end

    local refreshed, status, err = self:refreshToken(timeout)
    if refreshed == nil then
        return nil, status, err
    end

    return self.settings:accessToken(), nil, nil
end

function Api:authedRequest(method, path, body, query, timeout, options)
    local token, status, err = self:ensureValidToken(timeout)
    if token == nil then
        return nil, status, err
    end

    local data, req_status, req_err = self:rawRequest(method, path, body, query, token, timeout, options)
    if req_status == 401 then
        local refreshed, ref_status, ref_err = self:refreshToken(timeout)
        if refreshed == nil then
            return nil, ref_status or 401, ref_err or req_err
        end
        local retry_token = self.settings:accessToken()
        return self:rawRequest(method, path, body, query, retry_token, timeout, options)
    end

    return data, req_status, req_err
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

local function isSkoobHost(host)
    if type(host) ~= "string" then
        return false
    end
    local h = host:lower()
    return h == "skoob.com.br" or h:match("%.skoob%.com%.br$") ~= nil
end

local function extractDirectToken(trimmed)
    for _, param in ipairs({ "emailToken", "token" }) do
        local val = trimmed:match("[?&#]" .. param .. "=([^&#%s]+)")
        if val and val ~= "" then
            return url.unescape(val)
        end
    end

    local auth_tok = trimmed:match("^skoob://request%-auth/([%w%-_%.]+)")
    if auth_tok and auth_tok ~= "" then
        return auth_tok
    end
    return nil
end

function Api.extractEmailToken(raw)
    if type(raw) ~= "string" then
        return nil
    end
    local trimmed = raw:gsub("^%s+", ""):gsub("%s+$", "")
    if trimmed == "" then
        return nil
    end

    local direct = extractDirectToken(trimmed)
    if direct then
        return direct
    end

    local link_param = trimmed:match("[?&#]link=([^&#%s]+)")
    if link_param and link_param ~= "" then
        local decoded = url.unescape(link_param):gsub("^%s+", ""):gsub("%s+$", "")
        local nested = extractDirectToken(decoded)
        if nested then
            return nested
        end
    end

    if trimmed:find("://", 1, true) or trimmed:find("%s") then
        return nil
    end

    if #trimmed >= 16 and trimmed:match("^[%w%-_%.]+$") then
        return trimmed
    end
    return nil
end

function Api:resolveEmailToken(input, timeout)
    local direct = Api.extractEmailToken(input)
    if direct then
        return direct, nil
    end

    if type(input) ~= "string" then
        return nil, "invalid_link"
    end
    local trimmed = input:gsub("^%s+", ""):gsub("%s+$", "")
    local parsed = url.parse(trimmed)
    if not parsed or (parsed.scheme ~= "http" and parsed.scheme ~= "https") or not isSkoobHost(parsed.host) then
        return nil, "invalid_link"
    end

    local headers = {
        ["user-agent"] = "Mozilla/5.0",
    }
    local _body, status, net_err, resp_headers = self:performHttp(trimmed, "HEAD", headers, nil, timeout, { redirect = false })
    if net_err == nil and status == 405 then
        _body, status, net_err, resp_headers = self:performHttp(trimmed, "GET", headers, nil, timeout, { redirect = false })
    end
    if net_err ~= nil then
        return nil, net_err
    end

    local location = findHeader(resp_headers, "location")
    local token = Api.extractEmailToken(location)
    if token then
        return token, nil
    end
    return nil, "invalid_link"
end

function Api:signIn(email, password)
    local data, status, err = self:rawRequest("POST", "v1/user/signin-by-password", {
        email = email,
        password = password,
    }, nil, nil, nil, {
        arms_backoff = false,
        respect_backoff = false,
    })

    if data == nil then
        return nil, status, err
    end

    if type(data.token) ~= "string" or data.token == "" then
        return nil, status, "missing_token"
    end

    self.settings:setTokens(data.token, data.refresh_token, data.id)
    return data, status, nil
end

function Api:requestLoginLink(email, intention)
    local body = { email = email }
    if type(intention) == "string" and intention ~= "" then
        body.intention = intention
    end
    return self:rawRequest("POST", "v2/user/request-token", body, nil, nil, nil, {
        arms_backoff = false,
        respect_backoff = false,
        expect_json = false,
    })
end

function Api:signInByToken(token)
    local data, status, err = self:rawRequest("POST", "v2/user/signin", {
        token = token,
    }, nil, nil, nil, {
        arms_backoff = false,
        respect_backoff = false,
    })

    if data == nil then
        return nil, status, err
    end

    if type(data.token) ~= "string" or data.token == "" then
        return nil, status, "missing_token"
    end

    self.settings:setTokens(data.token, data.refresh_token, data.id)
    return data, status, nil
end

function Api:getMe()
    return self:authedRequest("GET", "v1/user/me")
end

function Api:searchBooks(query, page, limit)
    return self:authedRequest("GET", "v1/search/book", nil, {
        search_term = query,
        page = page or 1,
        limit = limit or 20,
        type = "book",
    })
end

function Api:getBookDetails(edition_id)
    return self:authedRequest("GET", "v1/book/" .. tostring(edition_id))
end

function Api:getBookOptions(edition_id)
    return self:authedRequest("GET", "v1/book/" .. tostring(edition_id) .. "/options")
end

function Api:getBookshelf(filter, page, limit, bookshelf_type, search_term, search_type)
    local query = {
        bookshelf_type = bookshelf_type or "all",
        filter = filter or "reading",
        page = page or 1,
        limit = limit or 30,
    }
    if type(search_term) == "string" then
        local trimmed = search_term:gsub("^%s+", ""):gsub("%s+$", "")
        if trimmed ~= "" then
            query.search_term = trimmed
            query.search_type = search_type or "title"
        end
    end
    return self:authedRequest("GET", "v1/bookshelf", nil, query)
end

function Api:setBookStatus(edition_id, status, timeout, options)
    local opts = {}
    if type(options) == "table" then
        for k, v in pairs(options) do
            opts[k] = v
        end
    end
    opts.expect_json = false
    return self:authedRequest("PUT", "v1/bookshelf/add", {
        edition_id = tonumber(edition_id),
        status = status,
    }, nil, timeout, opts)
end

function Api:postHistory(edition_id, progress_type, progress_value, text, is_spoiler, timeout, options)
    local body = {
        edition_id = tonumber(edition_id),
        progress = {
            type = progress_type,
            value = progress_value,
        },
    }

    if type(text) == "string" then
        local trimmed = text:gsub("^%s+", ""):gsub("%s+$", "")
        if trimmed ~= "" then
            body.text = trimmed
        end
    end

    if is_spoiler ~= nil then
        body.is_spoiler = is_spoiler == true
    end

    local opts = {}
    if type(options) == "table" then
        for k, v in pairs(options) do
            opts[k] = v
        end
    end
    opts.expect_json = false

    return self:authedRequest("POST", "v1/book/history", body, nil, timeout, opts)
end

function Api:getBookHistory(edition_id, page, limit, timeout, options)
    return self:authedRequest("GET", "v1/book/" .. tostring(edition_id) .. "/history", nil, {
        page = page or 1,
        limit = limit or 1,
    }, timeout, options)
end

function Api:updateHistory(history_id, edition_id, progress_type, progress_value, text, is_spoiler, timeout, options)
    local body = {
        id = tostring(history_id),
        edition_id = tonumber(edition_id),
        progress = {
            type = progress_type,
            value = progress_value,
        },
    }

    if type(text) == "string" then
        local trimmed = text:gsub("^%s+", ""):gsub("%s+$", "")
        if trimmed ~= "" then
            body.text = trimmed
        end
    end

    if is_spoiler ~= nil then
        body.is_spoiler = is_spoiler == true
    end

    local opts = {}
    if type(options) == "table" then
        for k, v in pairs(options) do
            opts[k] = v
        end
    end
    opts.expect_json = false

    return self:authedRequest("PUT", "v1/book/history/" .. tostring(history_id), body, nil, timeout, opts)
end

function Api:getStatistics(year, timeout, options)
    return self:authedRequest("GET", "v1/user/statistics", nil, {
        year = tonumber(year) or tonumber(os.date("%Y")),
    }, timeout, options)
end

function Api:setBookRating(edition_id, rating, timeout, options)
    local opts = {}
    if type(options) == "table" then
        for k, v in pairs(options) do
            opts[k] = v
        end
    end
    opts.expect_json = false
    return self:authedRequest("PUT", "v1/book/" .. tostring(edition_id) .. "/rating", {
        rating = tonumber(rating),
    }, nil, timeout, opts)
end

function Api:getReadingGoal(year, timeout, options)
    return self:authedRequest("GET", "v1/bookshelf", nil, {
        bookshelf_type = "all",
        filter = "reading_goal",
        year = tostring(year or os.date("%Y")),
        page = 1,
        limit = 1,
    }, timeout, options)
end

function Api:getReadingDates(edition_id, timeout, options)
    return self:authedRequest("GET", "v1/book/" .. tostring(edition_id) .. "/reading-dates", nil, nil, timeout, options)
end

function Api:setReadingDates(edition_id, dates, timeout, options)
    local opts = {}
    if type(options) == "table" then
        for k, v in pairs(options) do
            opts[k] = v
        end
    end
    opts.expect_json = false
    return self:authedRequest("PUT", "v1/book/" .. tostring(edition_id) .. "/reading-dates", {
        dates = dates,
    }, nil, timeout, opts)
end

function Api:getBookQuotes(edition_id, page, limit, timeout, options)
    return self:authedRequest("GET", "v1/book/" .. tostring(edition_id) .. "/quotes", nil, {
        page = page or 1,
        limit = limit or 20,
    }, timeout, options)
end

function Api:createBookQuote(edition_id, title, description, color, timeout, options)
    local opts = {}
    if type(options) == "table" then
        for k, v in pairs(options) do
            opts[k] = v
        end
    end
    opts.expect_json = false
    return self:authedRequest("POST", "v1/book/quotes", {
        edition_id = tonumber(edition_id),
        title = tostring(title or ""),
        description = tostring(description or ""),
        color = tostring(color or "#0372C6"),
    }, nil, timeout, opts)
end

function Api:updateBookQuote(feed_id, edition_id, title, description, color, timeout, options)
    local opts = {}
    if type(options) == "table" then
        for k, v in pairs(options) do
            opts[k] = v
        end
    end
    opts.expect_json = false
    return self:authedRequest("PUT", "v1/book/quotes/" .. tostring(feed_id), {
        edition_id = tonumber(edition_id),
        title = tostring(title or ""),
        description = tostring(description or ""),
        color = tostring(color or "#0372C6"),
    }, nil, timeout, opts)
end

function Api:deleteBookQuote(edition_id, feed_id, timeout, options)
    local opts = {}
    if type(options) == "table" then
        for k, v in pairs(options) do
            opts[k] = v
        end
    end
    opts.expect_json = false
    return self:authedRequest(
        "DELETE",
        "v1/book/" .. tostring(edition_id) .. "/quotes/" .. tostring(feed_id),
        nil,
        nil,
        timeout,
        opts
    )
end

return Api
