local logger = require("logger")

local ZLib = {}

local function trim(text)
    if type(text) ~= "string" then
        return ""
    end
    return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function firstNonEmpty(...)
    local n = select("#", ...)
    for i = 1, n do
        local v = select(i, ...)
        if type(v) == "string" then
            local cleaned = trim(v)
            if cleaned ~= "" then
                return cleaned
            end
        elseif type(v) == "table" then
            local list = v[1] ~= nil and v or (type(v.items) == "table" and v.items or nil)
            if list and list[1] ~= nil then
                local first = type(list[1]) == "string" and trim(list[1]) or (type(list[1]) == "table" and trim(list[1].name or list[1].title or "")) or ""
                if first ~= "" then
                    return first
                end
            end
        end
    end
    return ""
end

local function cleanIsbn(raw)
    if type(raw) ~= "string" and type(raw) ~= "number" then
        return nil
    end
    local digits = tostring(raw):gsub("[%s%-]", ""):upper()
    if digits:match("^%d%d%d%d%d%d%d%d%d%d%d%d%d$") or digits:match("^%d%d%d%d%d%d%d%d%d[%dX]$") then
        return digits
    end
    return nil
end

local function isValidInstance(obj)
    return type(obj) == "table"
        and type(obj.performSearch) == "function"
        and type(obj.downloadBook) == "function"
        and type(obj.displaySearchResults) == "function"
end

local function tryRequire(name)
    local ok, mod = pcall(require, name)
    if ok and type(mod) == "table" then
        return mod
    end
    return nil
end

function ZLib.findInstance(ui)
    if type(ui) ~= "table" then
        return nil
    end
    for i = 1, #ui do
        local child = ui[i]
        if isValidInstance(child) then
            return child
        end
    end
    for _i, key in ipairs({ "zlibrary", "Z-library" }) do
        if isValidInstance(ui[key]) then
            return ui[key]
        end
    end
    return nil
end

function ZLib.loadModules(deps)
    deps = deps or {}
    local api = deps.api or tryRequire("zlibrary.api")
    local config = deps.config or tryRequire("zlibrary.config")
    local ui_mod = deps.ui or tryRequire("zlibrary.ui")
    if type(api) ~= "table" or type(config) ~= "table" then
        return nil
    end
    if type(api.search) ~= "function" or type(config.hasCredentials) ~= "function" then
        return nil
    end
    return {
        api = api,
        config = config,
        ui = ui_mod,
    }
end

function ZLib.isInstalled(ui, deps)
    return ZLib.findInstance(ui) ~= nil and ZLib.loadModules(deps) ~= nil
end

function ZLib.buildQueries(book, details)
    book = book or {}
    details = details or {}
    local queries = {}
    local seen = {}

    local function push(q)
        local cleaned = trim(q)
        if cleaned ~= "" and not seen[cleaned] then
            seen[cleaned] = true
            queries[#queries + 1] = cleaned
        end
    end

    local isbn = cleanIsbn(details.isbn13) or cleanIsbn(details.isbn10)
        or cleanIsbn(book.isbn13) or cleanIsbn(book.isbn10)
    if isbn then
        push(isbn)
    end

    local title = firstNonEmpty(details.title, book.title, book.book_title)
    local author = firstNonEmpty(details.authors, details.author, book.authors, book.author)
    if title ~= "" and author ~= "" then
        push(title .. " " .. author)
    elseif title ~= "" then
        push(title)
    elseif author ~= "" then
        push(author)
    end

    return queries
end

function ZLib.fallbackQuery(book, details)
    book = book or {}
    details = details or {}
    local title = firstNonEmpty(details.title, book.title, book.book_title)
    if title ~= "" then
        return title
    end
    local author = firstNonEmpty(details.authors, details.author, book.authors, book.author)
    if author ~= "" then
        return author
    end
    local queries = ZLib.buildQueries(book, details)
    return queries[1] or ""
end

function ZLib.openManualSearch(ui, query, deps)
    local instance = ZLib.findInstance(ui)
    local modules = ZLib.loadModules(deps)
    if instance and modules and modules.ui and type(modules.ui.showSearchDialog) == "function" then
        local ok, err = pcall(modules.ui.showSearchDialog, instance, query or "")
        if not ok then
            logger.warn("Skoob: Z-Library showSearchDialog failed:", tostring(err))
            return false
        end
        return true
    end
    return false
end

local function safeCall(fn, fallback)
    if type(fn) ~= "function" then
        return fallback
    end
    local ok, value = pcall(fn)
    if ok then
        return value
    end
    logger.warn("Skoob: Z-Library config call failed:", tostring(value))
    return fallback
end

function ZLib.searchAndAct(ui, book, details, opts)
    opts = opts or {}
    local instance = ZLib.findInstance(ui)
    local modules = ZLib.loadModules(opts.deps)
    if not instance or not modules then
        return { ok = false, reason = "not_installed" }
    end

    if opts.offline then
        return { ok = false, reason = "offline" }
    end

    local api = modules.api
    local config = modules.config
    local may_renew = opts.may_renew ~= false

    local function callLogin(retry_fn)
        local ok_l, err_l = pcall(instance.login, instance, function(login_ok)
            if login_ok then
                retry_fn()
            end
        end)
        if not ok_l then
            logger.warn("Skoob: Z-Library login failed:", tostring(err_l))
        end
    end

    if not safeCall(config.hasCredentials, false) then
        if type(instance.login) == "function" then
            if opts.notify then
                opts.notify("auth_required")
            end
            callLogin(function()
                local next_opts = {}
                for k, v in pairs(opts) do
                    next_opts[k] = v
                end
                next_opts.may_renew = false
                local retry_res = ZLib.searchAndAct(ui, book, details, next_opts)
                if type(opts.on_result) == "function" then
                    opts.on_result(retry_res)
                end
            end)
        end
        return { ok = false, reason = "auth_required" }
    end

    local queries = ZLib.buildQueries(book, details)
    if #queries == 0 then
        return { ok = false, reason = "empty_query" }
    end

    local user_session = safeCall(config.getUserSession, nil)
    local user_id = type(user_session) == "table" and user_session.user_id or nil
    local user_key = type(user_session) == "table" and user_session.user_key or nil
    local languages = safeCall(config.getSearchLanguages, nil)
    local extensions = safeCall(config.getSearchExtensions, nil)
    local order = safeCall(config.getSearchOrder, nil)
    local content_type = safeCall(config.getSearchContentType, nil)

    local function runSearches()
        local last_error = nil
        local last_query = queries[#queries]
        for idx, query in ipairs(queries) do
            local ok, res = pcall(api.search, query, user_id, user_key, languages, extensions, order, 1, content_type)
            if not ok then
                last_error = { error = tostring(res) }
                last_query = query
                if idx == #queries then
                    return nil, query, last_error
                end
            elseif type(res) == "table" and res.error then
                if res.api_error == "Access denied" or idx == #queries then
                    return nil, query, res
                end
                last_error = res
                last_query = query
            elseif type(res) == "table" and type(res.results) == "table" and #res.results > 0 then
                return res.results, query, nil
            end
        end
        if last_error ~= nil then
            return nil, last_query, last_error
        end
        return {}, last_query, nil
    end

    local results, matched_query, err_res
    if type(opts.with_loading) == "function" then
        results, matched_query, err_res = opts.with_loading(runSearches)
    else
        results, matched_query, err_res = runSearches()
    end

    if err_res ~= nil then
        if err_res.api_error == "Access denied" and may_renew and type(instance.login) == "function" then
            if opts.notify then
                opts.notify("auth_required")
            end
            callLogin(function()
                local next_opts = {}
                for k, v in pairs(opts) do
                    next_opts[k] = v
                end
                next_opts.may_renew = false
                local retry_res = ZLib.searchAndAct(ui, book, details, next_opts)
                if type(opts.on_result) == "function" then
                    opts.on_result(retry_res)
                end
            end)
            return { ok = false, reason = "auth_required" }
        end
        return { ok = false, reason = "search_error", error = tostring(err_res.error or "search_error") }
    end

    if not results or #results == 0 then
        return {
            ok = false,
            reason = "no_results",
            fallback_query = ZLib.fallbackQuery(book, details),
        }
    end

    local mode = opts.mode == "download" and "download" or "search"
    if mode == "download" then
        local target = results[1]
        local ok_dl, err_dl = pcall(instance.downloadBook, instance, target)
        if not ok_dl then
            logger.warn("Skoob: Z-Library downloadBook failed:", tostring(err_dl))
            return { ok = false, reason = "download_error", error = tostring(err_dl) }
        end
        return { ok = true, action = "download", book = target, query = matched_query }
    end

    if type(config.addSearchHistory) == "function" then
        local ok, err = pcall(config.addSearchHistory, matched_query)
        if not ok then
            logger.warn("Skoob: Z-Library addSearchHistory failed:", tostring(err))
        end
    end

    local ok_disp, err_disp = pcall(function()
        instance.current_search_query = matched_query
        instance.current_search_content_type = content_type
        instance.current_search_filters = {
            languages = languages,
            extensions = extensions,
            order = order,
        }
        instance.current_search_api_page_loaded = 1
        instance.all_search_results_data = results
        instance.has_more_api_results = true
        instance:displaySearchResults(results, matched_query)
    end)
    if not ok_disp then
        logger.warn("Skoob: Z-Library displaySearchResults failed:", tostring(err_disp))
        return { ok = false, reason = "display_error", error = tostring(err_disp) }
    end
    return { ok = true, action = "search", count = #results, query = matched_query }
end

return ZLib
