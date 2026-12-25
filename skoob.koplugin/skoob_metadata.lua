local I18n = require("skoob_i18n")
local logger = require("logger")

local _ = I18n._
local T = I18n.T

local Metadata = {}

local MANAGED_PROP_KEYS = {
    "title",
    "display_title",
    "authors",
    "publisher",
    "year",
    "identifiers",
    "language",
    "keywords",
    "description",
}

local function trim(text)
    if text == nil then
        return ""
    end
    return (tostring(text):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function firstNonEmpty(...)
    local n = select("#", ...)
    for i = 1, n do
        local v = select(i, ...)
        if type(v) == "string" or type(v) == "number" then
            local cleaned = trim(v)
            if cleaned ~= "" then
                return cleaned
            end
        end
    end
    return ""
end

local function sanitizeId(id)
    local raw = tostring(id or ""):gsub("[^%w_-]", "")
    if raw == "" then
        return nil
    end
    if #raw > 64 then
        local h = 5381
        for i = 1, #raw do
            h = (h * 33 + raw:byte(i)) % 4294967296
        end
        return raw:sub(1, 32) .. "_" .. string.format("%08x", h)
    end
    return raw
end

local function copyTable(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for k, v in pairs(value) do
        out[k] = copyTable(v)
    end
    return out
end

local function fileExtension(path)
    if type(path) ~= "string" then
        return ".jpg"
    end
    local ext = path:match("(%.[^/%.]+)$")
    if ext and #ext <= 6 then
        return ext:lower()
    end
    return ".jpg"
end

local function defaultEnsureDir(path)
    if type(path) ~= "string" or path == "" then
        return false
    end
    path = path:gsub("/+$", "")
    if path == "" then
        return false
    end
    local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
    if not ok_lfs or type(lfs) ~= "table" then
        return false
    end
    if lfs.attributes(path, "mode") == "directory" then
        return true
    end
    local parent = path:match("^(.*)/[^/]+$")
    if parent and parent ~= "" and parent ~= path then
        defaultEnsureDir(parent)
    end
    return lfs.mkdir(path) == true
end

local function defaultFileExists(path)
    if type(path) ~= "string" or path == "" then
        return false
    end
    local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
    if ok_lfs and type(lfs) == "table" then
        local size = lfs.attributes(path, "size")
        return type(size) == "number" and size > 0
    end
    local fh = io.open(path, "rb")
    if fh == nil then
        return false
    end
    local size = fh:seek("end")
    fh:close()
    return type(size) == "number" and size > 0
end

local function defaultReadFile(path)
    local fh = io.open(path, "rb")
    if fh == nil then
        return nil
    end
    local data = fh:read("*a")
    fh:close()
    return data
end

local function defaultWriteFile(path, data)
    local tmp = path .. ".part"
    local fh = io.open(tmp, "wb")
    if fh == nil then
        return false
    end
    local ok_write = fh:write(data)
    local ok_close = fh:close()
    if not ok_write or not ok_close then
        os.remove(tmp)
        return false
    end
    if os.rename(tmp, path) then
        return true
    end
    local bak = path .. ".bak"
    os.remove(bak)
    local moved_old = os.rename(path, bak)
    if os.rename(tmp, path) then
        if moved_old then
            os.remove(bak)
        end
        return true
    end
    if moved_old then
        os.rename(bak, path)
    end
    os.remove(tmp)
    return false
end

local function defaultRemoveFile(path)
    if type(path) ~= "string" or path == "" then
        return false
    end
    local ok, err = os.remove(path)
    if ok then
        return true
    end
    if type(err) == "string" and err:lower():find("no such file", 1, true) ~= nil then
        return true
    end
    logger.warn("Skoob: os.remove failed for", path, tostring(err))
    return false
end

local function defaultDocSettingsMod()
    local ok, mod = pcall(require, "docsettings")
    if ok and type(mod) == "table" then
        return mod
    end
    return nil
end

local function defaultBookInfoManager()
    local candidates = {
        "bookinfomanager",
        "coverbrowser/bookinfomanager",
        "plugins/coverbrowser.koplugin/bookinfomanager",
        "apps/filemanager/filemanagerbookinfo",
    }
    for _i, name in ipairs(candidates) do
        local mod = package.loaded[name]
        if type(mod) == "table" and type(mod.deleteBookInfo) == "function" then
            return mod
        end
    end
    return nil
end

local function defaultUIManager()
    local ok, mod = pcall(require, "ui/uimanager")
    if ok and type(mod) == "table" then
        return mod
    end
    return nil
end

local function defaultEventCls()
    local ok, mod = pcall(require, "ui/event")
    if ok and type(mod) == "table" then
        return mod
    end
    return nil
end

local function defaultBackupDir()
    local ok, DataStorage = pcall(require, "datastorage")
    if ok and type(DataStorage) == "table" and type(DataStorage.getDataDir) == "function" then
        return DataStorage:getDataDir() .. "/cache/skoob_meta_backups"
    end
    return nil
end

local function buildDeps(deps)
    deps = deps or {}
    return {
        ensure_dir = deps.ensure_dir or defaultEnsureDir,
        file_exists = deps.file_exists or defaultFileExists,
        read_file = deps.read_file or defaultReadFile,
        write_file = deps.write_file or defaultWriteFile,
        remove_file = deps.remove_file or defaultRemoveFile,
        doc_settings_mod = deps.doc_settings_mod ~= nil and deps.doc_settings_mod or defaultDocSettingsMod(),
        book_info_manager = deps.book_info_manager ~= nil and deps.book_info_manager or defaultBookInfoManager(),
        ui_manager = deps.ui_manager ~= nil and deps.ui_manager or defaultUIManager(),
        event_cls = deps.event_cls ~= nil and deps.event_cls or defaultEventCls(),
        backup_dir = deps.backup_dir ~= nil and deps.backup_dir or defaultBackupDir(),
    }
end

function Metadata.stripHtml(text)
    if type(text) ~= "string" then
        return ""
    end
    local clean = text:gsub("<br%s*/?>", "\n")
        :gsub("</p%s*>", "\n\n")
        :gsub("<[^>]+>", "")
    clean = clean:gsub("&nbsp;", " ")
        :gsub("&quot;", '"')
        :gsub("&#39;", "'")
        :gsub("&lt;", "<")
        :gsub("&gt;", ">")
        :gsub("&amp;", "&")
    clean = clean:gsub("[ \t]+", " "):gsub("\n%s+", "\n"):gsub("^%s+", ""):gsub("%s+$", "")
    return clean
end

function Metadata.formatTitle(title, subtitle)
    local t = trim(title)
    local s = trim(subtitle)
    if t == "" then
        return s
    end
    if s == "" then
        return t
    end
    if t:lower():find(s:lower(), 1, true) ~= nil then
        return t
    end
    return t .. ": " .. s
end

local function extractStringOrList(value, sep)
    if type(value) == "string" then
        local cleaned = trim(value)
        return cleaned ~= "" and cleaned or nil
    end
    if type(value) ~= "table" then
        return nil
    end
    local list = (#value > 0) and value or (type(value.items) == "table" and value.items or value)
    local parts = {}
    local seen = {}
    for _i, item in ipairs(list) do
        local name = nil
        if type(item) == "string" then
            name = trim(item)
        elseif type(item) == "table" then
            name = trim(item.name or item.title or item.label or "")
        end
        if name ~= nil and name ~= "" and not seen[name:lower()] then
            seen[name:lower()] = true
            parts[#parts + 1] = name
        end
    end
    if #parts == 0 then
        return nil
    end
    return table.concat(parts, sep or ", ")
end

local function firstNonEmptyList(sep, ...)
    local n = select("#", ...)
    for i = 1, n do
        local extracted = extractStringOrList(select(i, ...), sep)
        if extracted ~= nil and extracted ~= "" then
            return extracted
        end
    end
    return nil
end

local function extractYear(...)
    local n = select("#", ...)
    for i = 1, n do
        local raw = select(i, ...)
        if type(raw) == "number" then
            if raw > 0 then
                return tostring(math.floor(raw))
            end
        elseif type(raw) == "string" then
            local cleaned = trim(raw)
            local num = tonumber(cleaned)
            if cleaned ~= "" and (num == nil or num > 0) then
                return cleaned
            end
        end
    end
    return ""
end

local function extractSynopsis(details, book)
    if type(details) == "table" then
        local about = details.about
        if type(about) == "string" then
            local syn = Metadata.stripHtml(about)
            if syn ~= "" then return syn end
        elseif type(about) == "table" and type(about.description) == "string" then
            local syn = Metadata.stripHtml(about.description)
            if syn ~= "" then return syn end
        end
        if type(details.description) == "string" then
            local syn = Metadata.stripHtml(details.description)
            if syn ~= "" then return syn end
        end
        if type(details.synopsis) == "string" then
            local syn = Metadata.stripHtml(details.synopsis)
            if syn ~= "" then return syn end
        end
    end
    if type(book) == "table" then
        if type(book.description) == "string" then
            local syn = Metadata.stripHtml(book.description)
            if syn ~= "" then return syn end
        end
        if type(book.synopsis) == "string" then
            local syn = Metadata.stripHtml(book.synopsis)
            if syn ~= "" then return syn end
        end
    end
    return ""
end

local function aboutItemByType(details, target_type)
    local about = type(details) == "table" and type(details.about) == "table" and details.about or nil
    if not about or type(about.items) ~= "table" then
        return nil
    end
    for _i, item in ipairs(about.items) do
        if type(item) == "table" and tostring(item.type or ""):lower() == target_type then
            local raw = (type(item.value) == "string" and trim(item.value) ~= "") and item.value or item.label
            if type(raw) == "string" or type(raw) == "number" then
                local cleaned = trim(raw)
                if cleaned ~= "" then
                    return cleaned
                end
            end
        end
    end
    return nil
end

function Metadata.buildCustomProps(book, details, options)
    book = type(book) == "table" and book or {}
    details = type(details) == "table" and details or {}
    options = type(options) == "table" and options or {}

    local props = {}
    local count = 0

    local function setField(key, value)
        local cleaned = trim(value)
        if cleaned ~= "" then
            props[key] = cleaned
            count = count + 1
        end
    end

    local title = Metadata.formatTitle(
        firstNonEmpty(details.title, book.title, book.book_title),
        firstNonEmpty(details.subtitle, book.subtitle)
    )
    setField("title", title)

    local authors = firstNonEmptyList("\n", details.authors, details.author, book.authors, book.author)
    setField("authors", authors)

    local publisher = firstNonEmpty(details.publisher, options.publisher_name, options.publisher, book.publisher)
    local year = extractYear(details.year, aboutItemByType(details, "year"), options.year, book.year)
    local isbn = firstNonEmpty(details.isbn13, details.isbn10, book.isbn13, book.isbn10)

    setField("publisher", publisher)
    setField("year", year)
    setField("identifiers", isbn)

    local language = firstNonEmptyList(", ", details.language, details.lang, options.language, book.language)
    setField("language", language)

    local about = type(details.about) == "table" and details.about or nil
    local keywords = firstNonEmptyList(
        "\n",
        details.genres,
        details.categories,
        details.tags,
        about and about.genres or nil,
        about and about.categories or nil,
        about and about.tags or nil,
        book.genres,
        book.categories,
        book.tags
    )
    setField("keywords", keywords)

    local synopsis = extractSynopsis(details, book)
    local footer_parts = {}
    if publisher ~= "" then footer_parts[#footer_parts + 1] = T(_("Publisher: %1"), publisher) end
    if year ~= "" then footer_parts[#footer_parts + 1] = T(_("Year: %1"), year) end
    if isbn ~= "" then footer_parts[#footer_parts + 1] = T(_("ISBN: %1"), isbn) end

    local desc = synopsis
    if #footer_parts > 0 then
        local footer = table.concat(footer_parts, " • ")
        desc = desc ~= "" and (desc .. "\n\n" .. footer) or footer
    end
    setField("description", desc)

    return props, count
end

function Metadata.resolvePaths(doc_path, deps)
    local d = buildDeps(deps)
    local ds_mod = d.doc_settings_mod
    if type(doc_path) ~= "string" or doc_path == "" or ds_mod == nil then
        return nil
    end
    local sidecar_dir = nil
    if type(ds_mod.getSidecarDir) == "function" then
        local ok, dir = pcall(ds_mod.getSidecarDir, ds_mod, doc_path)
        if ok and type(dir) == "string" and dir ~= "" then
            sidecar_dir = dir
        end
    end
    if sidecar_dir == nil then
        sidecar_dir = doc_path:gsub("%.[^/%.]+$", "") .. ".sdr"
    end

    local custom_metadata_file = nil
    if type(ds_mod.findCustomMetadataFile) == "function" then
        local ok, path = pcall(ds_mod.findCustomMetadataFile, ds_mod, doc_path)
        if ok and type(path) == "string" and path ~= "" then
            custom_metadata_file = path
        end
    end
    local default_metadata_file = sidecar_dir .. "/custom_metadata.lua"

    local existing_cover_file = nil
    if type(ds_mod.findCustomCoverFile) == "function" then
        local ok, path = pcall(ds_mod.findCustomCoverFile, ds_mod, doc_path)
        if ok and type(path) == "string" and path ~= "" then
            existing_cover_file = path
        end
    end

    return {
        sidecar_dir = sidecar_dir,
        custom_metadata_file = custom_metadata_file or default_metadata_file,
        has_custom_metadata = custom_metadata_file ~= nil,
        existing_cover_file = existing_cover_file,
        default_cover_file = sidecar_dir .. "/cover.jpg",
    }
end

local function refreshCaches(doc_path, props, ui, deps, clear_managed)
    if ui and ui.document and ui.document.file == doc_path then
        if type(ui.doc_props) == "table" then
            if clear_managed then
                for _i, key in ipairs(MANAGED_PROP_KEYS) do
                    ui.doc_props[key] = nil
                end
            end
            if type(props) == "table" then
                for k, v in pairs(props) do
                    ui.doc_props[k] = v
                end
                if props.title ~= nil and props.title ~= "" then
                    ui.doc_props.display_title = props.display_title or props.title
                end
            end
        end
        if type(ui.doc_settings) == "table" then
            if type(ui.doc_settings.getCustomCoverFile) == "function" then
                pcall(ui.doc_settings.getCustomCoverFile, ui.doc_settings, true)
            end
            if type(ui.doc_settings.getCustomMetadataFile) == "function" then
                pcall(ui.doc_settings.getCustomMetadataFile, ui.doc_settings, true)
            end
        end
    end

    local uim = deps.ui_manager
    local ev_cls = deps.event_cls
    if type(uim) == "table" and type(uim.broadcastEvent) == "function"
        and type(ev_cls) == "table" and type(ev_cls.new) == "function" then
        pcall(function()
            uim:broadcastEvent(ev_cls:new("InvalidateMetadataCache", doc_path))
        end)
        pcall(function()
            uim:broadcastEvent(ev_cls:new("BookMetadataChanged", doc_path))
        end)
    end

    local bim = deps.book_info_manager
    if bim ~= nil and type(bim.deleteBookInfo) == "function" then
        pcall(bim.deleteBookInfo, bim, doc_path)
    end
end

local function extractOriginalDocProps(ui, doc_path)
    if not ui or not ui.document or ui.document.file ~= doc_path then
        return nil
    end
    local orig = nil
    if type(ui.document.getProps) == "function" then
        local ok, p = pcall(ui.document.getProps, ui.document)
        if ok and type(p) == "table" then
            orig = copyTable(p)
        end
    end
    if orig == nil and type(ui.doc_props) == "table" then
        orig = copyTable(ui.doc_props)
    end
    if type(orig) == "table" then
        orig.display_title = nil
    end
    return orig
end

local function writeCustomProps(ds_mod, meta_path, doc_path, props, opts)
    opts = opts or {}
    if type(ds_mod.openSettingsFile) ~= "function" then
        return false, "no_open_settings_file"
    end
    local ok, ds = pcall(ds_mod.openSettingsFile, meta_path)
    if not ok or ds == nil then
        return false, "open_failed"
    end

    local existing_custom = nil
    local existing_doc_props = nil
    if type(ds.readSetting) == "function" then
        existing_custom = ds:readSetting("custom_props")
        existing_doc_props = ds:readSetting("doc_props")
    elseif type(ds.data) == "table" then
        existing_custom = ds.data.custom_props
        existing_doc_props = ds.data.doc_props
    end

    local next_custom
    if opts.replace == true or type(existing_custom) ~= "table" then
        next_custom = copyTable(props)
    else
        next_custom = copyTable(existing_custom)
        for k, v in pairs(props) do
            next_custom[k] = copyTable(v)
        end
    end

    if type(ds.saveSetting) == "function" then
        ds:saveSetting("custom_props", next_custom)
        if existing_doc_props == nil and type(opts.doc_props) == "table" then
            ds:saveSetting("doc_props", copyTable(opts.doc_props))
        end
    else
        ds.data = ds.data or {}
        ds.data.custom_props = next_custom
        if ds.data.doc_props == nil and type(opts.doc_props) == "table" then
            ds.data.doc_props = copyTable(opts.doc_props)
        end
    end
    if type(ds.flushCustomMetadata) == "function" then
        local ok_flush, res_flush = pcall(ds.flushCustomMetadata, ds, doc_path)
        if not ok_flush then
            logger.warn("Skoob: flushCustomMetadata failed:", tostring(res_flush))
            return false, tostring(res_flush)
        end
        if res_flush ~= true then
            logger.warn("Skoob: flushCustomMetadata returned non-true:", tostring(res_flush))
            return false, "flush_failed"
        end
        return true
    end
    return false, "no_flush_custom_metadata"
end

local function readCustomProps(ds_mod, meta_path)
    if type(ds_mod.openSettingsFile) ~= "function" then
        return nil
    end
    local ok, ds = pcall(ds_mod.openSettingsFile, meta_path)
    if not ok or ds == nil then
        return nil
    end
    local props = nil
    if type(ds.readSetting) == "function" then
        props = ds:readSetting("custom_props")
    elseif type(ds.data) == "table" then
        props = ds.data.custom_props
    end
    return type(props) == "table" and copyTable(props) or nil
end

function Metadata.cleanupBackup(backup, deps)
    if type(backup) ~= "table" then
        return
    end
    local d = buildDeps(deps)
    if type(backup.cover_backup_path) == "string" and backup.cover_backup_path ~= "" then
        d.remove_file(backup.cover_backup_path)
    end
end

function Metadata.apply(opts)
    opts = opts or {}
    local doc_path = opts.doc_path
    local d = buildDeps(opts.deps)
    if type(doc_path) ~= "string" or doc_path == "" then
        return { ok = false, reason = "no_doc_path" }
    end
    if d.doc_settings_mod == nil then
        return { ok = false, reason = "no_doc_settings" }
    end

    local props, count = Metadata.buildCustomProps(opts.book, opts.details, opts.options)
    if count == 0 then
        return { ok = false, reason = "empty_metadata" }
    end

    local paths = Metadata.resolvePaths(doc_path, d)
    if paths == nil then
        return { ok = false, reason = "no_sidecar_paths" }
    end

    local sidecar_ready = d.ensure_dir(paths.sidecar_dir)
    if not sidecar_ready and type(d.doc_settings_mod.getCustomLocationCandidates) == "function" then
        local ok_c, cands = pcall(d.doc_settings_mod.getCustomLocationCandidates, d.doc_settings_mod, doc_path)
        if ok_c and type(cands) == "table" then
            for _i, cand in ipairs(cands) do
                if type(cand) == "string" and cand ~= "" then
                    local cand_dir = cand:match("^(.*)/[^/]+$") or cand
                    if d.ensure_dir(cand_dir) then
                        sidecar_ready = true
                        break
                    end
                end
            end
        end
    end
    if not sidecar_ready then
        return { ok = false, reason = "sidecar_dir_failed" }
    end

    local created_backup_file = nil
    local backup = type(opts.existing_backup) == "table" and copyTable(opts.existing_backup) or nil
    if backup == nil then
        local orig_props = paths.has_custom_metadata and readCustomProps(d.doc_settings_mod, paths.custom_metadata_file) or nil
        local raw_meta = nil
        if paths.has_custom_metadata and orig_props == nil then
            raw_meta = d.read_file(paths.custom_metadata_file)
        end
        backup = {
            had_custom_metadata = paths.has_custom_metadata,
            custom_metadata_path = paths.custom_metadata_file,
            custom_props = orig_props,
            raw_custom_metadata = raw_meta,
            had_custom_cover = paths.existing_cover_file ~= nil,
            cover_orig_path = paths.existing_cover_file,
            cover_backup_path = nil,
        }
        if paths.existing_cover_file then
            local safe_id = sanitizeId(opts.digest or doc_path)
            if not d.backup_dir or not safe_id or not d.ensure_dir(d.backup_dir) then
                return { ok = false, reason = "cover_backup_failed" }
            end
            local existing_bytes = d.read_file(paths.existing_cover_file)
            if not existing_bytes or #existing_bytes == 0 then
                return { ok = false, reason = "cover_backup_failed" }
            end
            local bak_path = d.backup_dir .. "/meta_backup_" .. safe_id .. fileExtension(paths.existing_cover_file)
            if not d.write_file(bak_path, existing_bytes) then
                return { ok = false, reason = "cover_backup_failed" }
            end
            backup.cover_backup_path = bak_path
            created_backup_file = bak_path
        end
    end

    local ok_meta, meta_err = writeCustomProps(d.doc_settings_mod, paths.custom_metadata_file, doc_path, props, {
        doc_props = extractOriginalDocProps(opts.ui, doc_path),
    })
    if not ok_meta then
        if created_backup_file then
            d.remove_file(created_backup_file)
        end
        return { ok = false, reason = meta_err or "write_metadata_failed" }
    end

    if type(d.doc_settings_mod.findCustomMetadataFile) == "function" then
        local ok_found, actual_meta = pcall(d.doc_settings_mod.findCustomMetadataFile, d.doc_settings_mod, doc_path)
        if ok_found and type(actual_meta) == "string" and actual_meta ~= "" then
            backup.applied_metadata_path = actual_meta
        end
    end

    local cover_dir = (type(backup.applied_metadata_path) == "string" and backup.applied_metadata_path:match("^(.*)/[^/]+$"))
        or paths.sidecar_dir
    local cover_applied = false
    local cover_write_failed = false
    local cover_expected = opts.cover_expected ~= false
    local cover_src = opts.cover_src
    if type(cover_src) == "string" and cover_src ~= "" and d.file_exists(cover_src) then
        local bytes = d.read_file(cover_src)
        if bytes and #bytes > 0 then
            local dest_cover = cover_dir .. "/cover" .. fileExtension(cover_src)
            if d.write_file(dest_cover, bytes) then
                if paths.existing_cover_file and paths.existing_cover_file ~= dest_cover then
                    d.remove_file(paths.existing_cover_file)
                end
                if backup.applied_cover_path and backup.applied_cover_path ~= dest_cover then
                    d.remove_file(backup.applied_cover_path)
                end
                cover_applied = true
                backup.applied_cover_path = dest_cover
            else
                cover_write_failed = true
            end
        end
    end

    local cover_pending = cover_expected and not cover_applied and not cover_write_failed
    refreshCaches(doc_path, props, opts.ui, d, true)

    return {
        ok = true,
        applied_fields = count,
        cover_applied = cover_applied,
        cover_pending = cover_pending,
        cover_write_failed = cover_write_failed,
        backup = backup,
        props = props,
    }
end

function Metadata.restore(opts)
    opts = opts or {}
    local doc_path = opts.doc_path
    local backup = type(opts.backup) == "table" and opts.backup or {}
    local d = buildDeps(opts.deps)
    if type(doc_path) ~= "string" or doc_path == "" then
        return { ok = false, reason = "no_doc_path" }
    end
    if d.doc_settings_mod == nil then
        return { ok = false, reason = "no_doc_settings" }
    end

    local paths = Metadata.resolvePaths(doc_path, d)
    if paths == nil then
        return { ok = false, reason = "no_sidecar_paths" }
    end

    local restored_previous = false
    local meta_path = (paths.has_custom_metadata and paths.custom_metadata_file)
        or backup.applied_metadata_path
        or backup.custom_metadata_path
        or paths.custom_metadata_file

    if backup.had_custom_metadata and type(backup.custom_props) == "table" then
        local ok_meta, meta_err = writeCustomProps(d.doc_settings_mod, meta_path, doc_path, backup.custom_props, {
            replace = true,
        })
        if not ok_meta then
            return { ok = false, reason = meta_err or "restore_metadata_failed" }
        end
        restored_previous = true
    elseif backup.had_custom_metadata and type(backup.raw_custom_metadata) == "string" and backup.raw_custom_metadata ~= "" then
        if not d.write_file(meta_path, backup.raw_custom_metadata) then
            return { ok = false, reason = "restore_metadata_failed" }
        end
        restored_previous = true
    else
        local removed = {}
        local function removeOnce(p)
            if type(p) == "string" and p ~= "" and not removed[p] then
                removed[p] = true
                return d.remove_file(p)
            end
            return true
        end
        if not removeOnce(meta_path) then
            return { ok = false, reason = "remove_metadata_failed" }
        end
        removeOnce(backup.applied_metadata_path)
        removeOnce(backup.custom_metadata_path)
        if paths.has_custom_metadata then
            removeOnce(paths.custom_metadata_file)
        end
    end

    local applied_cover = backup.applied_cover_path
    if backup.had_custom_cover and backup.cover_orig_path and backup.cover_backup_path then
        local bak_bytes = d.read_file(backup.cover_backup_path)
        if not bak_bytes or #bak_bytes == 0 then
            return { ok = false, reason = "cover_restore_failed" }
        end
        if not d.write_file(backup.cover_orig_path, bak_bytes) then
            return { ok = false, reason = "cover_restore_failed" }
        end
        if applied_cover and applied_cover ~= backup.cover_orig_path then
            d.remove_file(applied_cover)
        end
        d.remove_file(backup.cover_backup_path)
        restored_previous = true
    elseif applied_cover and applied_cover ~= backup.cover_orig_path then
        d.remove_file(applied_cover)
    end

    local next_props = backup.had_custom_metadata and backup.custom_props or nil
    if next_props == nil and opts.ui and opts.ui.document and opts.ui.document.file == doc_path then
        if type(opts.ui.document.getProps) == "function" then
            local ok, orig = pcall(opts.ui.document.getProps, opts.ui.document)
            if ok and type(orig) == "table" then
                next_props = orig
            end
        end
    end
    refreshCaches(doc_path, next_props, opts.ui, d, true)

    return {
        ok = true,
        restored_previous = restored_previous,
    }
end

return Metadata
