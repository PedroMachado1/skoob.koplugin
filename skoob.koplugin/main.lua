local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local Dispatcher = require("dispatcher")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")

local Api = require("skoob_api")
local Covers = require("skoob_covers")
local Dialogs = require("skoob_dialogs")
local I18n = require("skoob_i18n")
local LinkLogin = require("skoob_link_login")
local Metadata = require("skoob_metadata")
local Quotes = require("skoob_quotes")
local Settings = require("skoob_settings")
local SkoobHub = require("skoob_hub")
local SkoobPopup = require("skoob_popup")
local SkoobZlib = require("skoob_zlibrary")
local Stats = require("skoob_stats")
local Sync = require("skoob_sync")

local _ = I18n._
local T = I18n.T

local Skoob = WidgetContainer:extend({
    name = "skoob",
    is_doc_only = false,
})

local SYNC_INTERVALS = { 0, 5, 15, 30, 60 }
local METADATA_SYNC_MODES = { "ask", "always", "never" }
local SECONDS_PER_MINUTE = 60
local PUSH_DEBOUNCE_SECONDS = 5
local SEARCH_MIN_LENGTH = 2
local STATS_TTL_SECONDS = 1800

local STATUSES = {
    { key = "reading", label_key = "Reading" },
    { key = "read", label_key = "Read" },
    { key = "want_to_read", label_key = "Want to read" },
    { key = "rereading", label_key = "Rereading" },
    { key = "abandoned", label_key = "Abandoned" },
}

local function localizedStatuses()
    local out = {}
    for _i, item in ipairs(STATUSES) do
        out[#out + 1] = { key = item.key, label = _(item.label_key) }
    end
    return out
end

local function statusLabel(key)
    for _i, item in ipairs(STATUSES) do
        if item.key == key then
            return _(item.label_key)
        end
    end
    return key or _("No status")
end

local function metadataSyncModeLabel(mode)
    if mode == "always" then
        return _("Always")
    elseif mode == "never" then
        return _("Never")
    end
    return _("Ask")
end

local function trim(text)
    return (tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function formatProgress(progress_type, progress_value)
    if progress_type == "pages" then
        return T(_("p. %1"), tostring(progress_value))
    end
    return tostring(progress_value) .. "%"
end

local function extractIsbn(raw_identifiers)
    if type(raw_identifiers) ~= "string" or raw_identifiers == "" then
        return nil
    end
    local isbn10 = nil
    for token in raw_identifiers:gmatch("[^%s,;]+") do
        local clean = token:gsub("-", ""):upper()
        if clean:match("^97[89]%d%d%d%d%d%d%d%d%d%d$") then
            return clean
        end
        if isbn10 == nil and clean:match("^%d%d%d%d%d%d%d%d%d[%dX]$") then
            isbn10 = clean
        end
    end
    return isbn10
end

function Skoob:init()
    self.settings = Settings:new()
    self.api = Api:new(self.settings, function()
        self:handleAuthExpired()
    end)
    self.sync = Sync:new(self.api, self.settings)
    self.covers = Covers:new()

    self.digest = nil
    self.pages_turned = 0
    self.push_task = nil
    self.interval_task = nil
    self.cover_task = nil
    self.load_more_task = nil
    self.auth_notified = false
    self.link_login = nil
    self.link_login_widget = nil
    self.active_hub = nil
    self.session_opened_at = nil
    self.opened_as_finished = false
    self.position = nil
    self.doc_summary = nil
    self.shelf_state = {
        filter = "reading",
        sort = "default",
        view_mode = self.settings:shelfView(),
        search_term = nil,
        items = {},
        page = 1,
        total_pages = 1,
        loading_more = false,
        offline = false,
        error = nil,
    }
    self.search_state = {
        query = "",
        items = {},
        offline = false,
        error = nil,
    }

    local interrupted = self.settings:takeInterruption()
    if interrupted ~= nil then
        logger.warn("Skoob: previous operation interrupted during", tostring(interrupted.label))
    end

    self:onDispatcherRegisterActions()
    self:registerHighlightAction()
    self.ui.menu:registerToMainMenu(self)
end

function Skoob:registerHighlightAction()
    if self.ui == nil or self.ui.highlight == nil or type(self.ui.highlight.addToHighlightDialog) ~= "function" then
        return
    end
    self.ui.highlight:addToHighlightDialog("12_skoob_quote", function(this, index)
        return {
            text = _("Quote on Skoob"),
            show_in_highlight_dialog_func = function()
                return self.settings:isConnected() and self:currentLink() ~= nil
            end,
            callback = function()
                local ann = (index and this.ui and this.ui.annotation and this.ui.annotation.annotations)
                    and this.ui.annotation.annotations[index] or nil
                local sel = this.selected_text or {}
                local raw_text = (ann and ann.text) or sel.text or ""
                local ok_u, util = pcall(require, "util")
                if ok_u and util and type(util.cleanupSelectedText) == "function" then
                    raw_text = util.cleanupSelectedText(raw_text)
                end
                local link = self:currentLink()
                local pageno = (ann and (ann.pageno or ann.page)) or sel.pageno or sel.page
                if pageno == nil and self.ui and self.ui.document and type(self.ui.document.getCurrentPage) == "function" then
                    local ok_p, cur_p = pcall(self.ui.document.getCurrentPage, self.ui.document)
                    if ok_p and cur_p ~= nil then
                        pageno = cur_p
                    end
                end
                local chapter = (ann and ann.chapter) or sel.chapter
                if (chapter == nil or chapter == "") and pageno ~= nil and self.ui and self.ui.toc and type(self.ui.toc.getTocTitleByPage) == "function" then
                    local ok_c, title = pcall(self.ui.toc.getTocTitleByPage, self.ui.toc, tonumber(pageno))
                    if ok_c and type(title) == "string" and title ~= "" then
                        chapter = title
                    end
                end
                local item = {
                    text = raw_text,
                    note = ann and ann.note or "",
                    color = (ann and ann.color) or (this and this._fallback_color) or nil,
                    pageno = tonumber(pageno),
                    chapter = chapter,
                }
                local norm = Quotes.normalizeAnnotation(item, self.settings:defaultQuoteColor())
                if type(this.onClose) == "function" then
                    this:onClose()
                end
                if not link or not norm then
                    self:notify(_("Could not read selected text."), 3)
                    return
                end
                local include_loc = self.settings:isEnabled("quote_include_location", false)
                local qmap = type(link.quote_map) == "table" and link.quote_map or {}
                local existing = qmap[norm.key]
                self:showQuoteEditorDialog({
                    edition_id = link.edition_id,
                    book_title = link.title,
                    digest = self.digest,
                    feed_id = (type(existing) == "table" and existing.skipped ~= true) and existing.feed_id or nil,
                    quote_key = norm.key,
                    title = norm.text,
                    description = Quotes.buildDescription(norm.note, norm, include_loc),
                    color = norm.color,
                })
            end,
        }
    end)
end

function Skoob:onDispatcherRegisterActions()
    Dispatcher:registerAction("skoob_open_panel", {
        category = "none",
        event = "SkoobOpenPanel",
        title = _("Skoob: Open Panel"),
        general = true,
    })
    Dispatcher:registerAction("skoob_open_shelf", {
        category = "none",
        event = "SkoobOpenShelf",
        title = _("Skoob: Open Bookshelf"),
        general = true,
    })
    Dispatcher:registerAction("skoob_open_profile", {
        category = "none",
        event = "SkoobOpenProfile",
        title = _("Skoob: Open Profile & Goal"),
        general = true,
    })
    Dispatcher:registerAction("skoob_sync_now", {
        category = "none",
        event = "SkoobSyncNow",
        title = _("Skoob: Sync now"),
        reader = true,
    })
    Dispatcher:registerAction("skoob_link_book", {
        category = "none",
        event = "SkoobLinkBook",
        title = _("Skoob: Link book"),
        reader = true,
    })
    Dispatcher:registerAction("skoob_set_status", {
        category = "none",
        event = "SkoobSetStatus",
        title = _("Skoob: Change status"),
        reader = true,
    })
end

function Skoob:isReaderOpen()
    return self.ui ~= nil and self.ui.document ~= nil
end

function Skoob:isOnline()
    return NetworkMgr:isConnected() and true or false
end

function Skoob:documentDigest()
    if self.ui == nil or self.ui.doc_settings == nil then
        return nil
    end

    local ok, digest = pcall(function()
        return self.ui.doc_settings:readSetting("partial_md5_checksum")
    end)

    if ok and type(digest) == "string" and digest ~= "" then
        return digest
    end

    return nil
end

function Skoob:documentPath()
    if self.ui == nil or self.ui.document == nil then
        return nil
    end
    local file = self.ui.document.file
    if type(file) == "string" and file ~= "" then
        return file
    end
    return nil
end

function Skoob:fileExists(path)
    if type(path) ~= "string" or path == "" then
        return false
    end
    local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
    if ok_lfs and type(lfs) == "table" and type(lfs.attributes) == "function" then
        return lfs.attributes(path, "mode") == "file"
    end
    local fh = io.open(path, "rb")
    if fh == nil then
        return false
    end
    fh:close()
    return true
end

function Skoob:openLinkedBook(edition_id)
    local digest, link = self:findLinkByEdition(edition_id)
    if link == nil or type(link.doc_path) ~= "string" or link.doc_path == "" then
        return { ok = false, reason = "no_doc_path" }
    end

    local doc_path = link.doc_path
    if not self:fileExists(doc_path) then
        UIManager:show(ConfirmBox:new({
            text = _("File not found on device. Clear saved path?"),
            ok_text = _("Clear path"),
            cancel_text = _("Cancel"),
            ok_callback = function()
                link.doc_path = nil
                self.settings:setLink(digest, link)
                if self.active_hub then
                    local top = self.active_hub:currentPage()
                    if top and top.name == "book_detail" and type(top.data) == "table" and top.data.book
                        and tonumber(top.data.book.edition_id) == tonumber(edition_id) then
                        top.data.can_open_book = false
                        top.data.can_manage_metadata = false
                        top.data.metadata_applied = false
                    end
                    self.active_hub:refresh()
                end
                self:notify(_("Saved path cleared."), 2)
            end,
        }))
        return { ok = false, reason = "missing_file" }
    end

    local hub = self.active_hub
    if hub then
        self.active_hub = nil
        if type(hub.cancelCoverQueue) == "function" then
            pcall(hub.cancelCoverQueue, hub)
        end
        UIManager:close(hub)
    end

    local ok_open, open_err
    if self.ui and type(self.ui.switchDocument) == "function" then
        ok_open, open_err = pcall(self.ui.switchDocument, self.ui, doc_path)
    else
        local ok_rui, ReaderUI = pcall(require, "apps/reader/readerui")
        if not ok_rui or type(ReaderUI) ~= "table" or type(ReaderUI.showReader) ~= "function" then
            self:notify(T(_("Could not open book (%1)."), tostring(ReaderUI or _("error"))), 4)
            return { ok = false, reason = "no_reader_ui" }
        end
        ok_open, open_err = pcall(ReaderUI.showReader, ReaderUI, doc_path)
    end

    if not ok_open then
        self:notify(T(_("Could not open book (%1)."), tostring(open_err or _("error"))), 4)
        return { ok = false, reason = "open_failed", error = open_err }
    end
    return { ok = true, doc_path = doc_path }
end

function Skoob:docProps()
    local props = (self.ui and self.ui.doc_props) or {}
    local raw = {}
    if self.ui and self.ui.document and type(self.ui.document.getProps) == "function" then
        local ok, result = pcall(function()
            return self.ui.document:getProps()
        end)
        if ok and type(result) == "table" then
            raw = result
        end
    end
    return {
        title = trim(props.display_title or props.title or raw.title or ""),
        author = trim(props.authors or raw.authors or ""),
        isbn = extractIsbn(raw.identifiers or props.identifiers),
    }
end

function Skoob:currentPercent()
    local view = self.ui and (self.ui.paging or self.ui.rolling)
    if view == nil then
        return nil
    end

    local ok, percent = pcall(function()
        return view:getLastPercent()
    end)

    if not ok or type(percent) ~= "number" then
        return nil
    end

    return percent
end

function Skoob:currentLink()
    return self.settings:getLink(self.digest)
end

function Skoob:findLinkByEdition(edition_id)
    local target = tonumber(edition_id)
    if target == nil then
        return nil, nil
    end
    local cur = self:currentLink()
    if cur ~= nil and tonumber(cur.edition_id) == target then
        return self.digest, cur
    end
    local links = self.settings:links()
    for digest, link in pairs(links) do
        if type(link) == "table" and tonumber(link.edition_id) == target then
            return digest, link
        end
    end
    return nil, nil
end

function Skoob:userLabel()
    local connected = self.settings:isConnected()
    local user = self.settings:user()
    if user and (user.name or user.username) then
        return user.name or user.username
    end
    return connected and _("Connected") or _("Not connected")
end

function Skoob:handleAuthExpired()
    self.settings:set("access_token", nil)
    self.settings:set("refresh_token", nil)
    self:cancelAllTasks()
    if self.active_hub then
        self.active_hub:cancelCoverQueue()
        self.active_hub:update({
            connected = false,
            page_stack = {},
        })
    end
    if not self.auth_notified then
        self.auth_notified = true
        self:notify(_("Skoob session expired. Please sign in again in the Skoob Panel."), 4)
    end
end

function Skoob:notify(text, timeout)
    UIManager:show(InfoMessage:new({
        text = text,
        timeout = timeout or 3,
    }))
end

function Skoob:cancelTask(task)
    if task ~= nil then
        UIManager:unschedule(task)
    end
    return nil
end

function Skoob:cancelAllTasks()
    self.push_task = self:cancelTask(self.push_task)
    self.interval_task = self:cancelTask(self.interval_task)
    self.cover_task = self:cancelTask(self.cover_task)
    self.load_more_task = self:cancelTask(self.load_more_task)
end

function Skoob:scheduleCoverDownload(edition_id, cover_url)
    if not edition_id or not Covers.isAllowedUrl(cover_url) then
        return
    end
    if self.covers:cachedPath(edition_id) ~= nil or not self:isOnline() then
        return
    end
    self.cover_task = self:cancelTask(self.cover_task)
    self.cover_task = function()
        self.cover_task = nil
        if self:isOnline() then
            self.covers:download(edition_id, cover_url)
        end
    end
    UIManager:scheduleIn(0.3, self.cover_task)
end

function Skoob:schedulePush()
    if not self.settings:isConnected() or not self.settings:isEnabled("auto_sync", true) then
        return
    end
    if self:currentLink() == nil then
        return
    end

    self.push_task = self:cancelTask(self.push_task)
    self.push_task = function()
        self.push_task = nil
        if self.settings:isEnabled("auto_sync", true) then
            self:syncCurrentBook({ silent = true })
        end
    end
    UIManager:scheduleIn(PUSH_DEBOUNCE_SECONDS, self.push_task)
end

function Skoob:scheduleIntervalSync()
    self.interval_task = self:cancelTask(self.interval_task)
    if not self.settings:isConnected() or not self.settings:isEnabled("auto_sync", true) then
        return
    end
    local link = self:currentLink()
    if link == nil then
        return
    end
    local skip_auto = link.status == "read"
        or link.status == "abandoned"
        or (self.opened_as_finished and link.status ~= "rereading")
    if skip_auto then
        return
    end

    local minutes = self.settings:syncIntervalMinutes()
    if minutes == nil or minutes <= 0 then
        return
    end

    self.interval_task = function()
        self.interval_task = nil
        if self:isReaderOpen() then
            self:syncCurrentBook({ silent = true })
            self:flushOutboxQuietly()
            self:scheduleIntervalSync()
        end
    end
    UIManager:scheduleIn(minutes * SECONDS_PER_MINUTE, self.interval_task)
end

function Skoob:localReadingDates(digest, opts)
    opts = type(opts) == "table" and opts or {}
    local target_digest = digest or self.digest
    local link = target_digest and self.settings:getLink(target_digest) or nil
    local doc_settings = (target_digest == self.digest and self.ui and self.ui.doc_settings) or nil
    local exclude_after_ts = nil
    if opts.finished_before_session and target_digest == self.digest and self.session_opened_at then
        exclude_after_ts = self.session_opened_at
    end
    return Stats.extractReadingDates(target_digest, {
        ui = (target_digest == self.digest) and self.ui or nil,
        doc_settings = doc_settings,
        doc_summary = opts.doc_summary,
        is_finished = opts.is_finished == true,
        exclude_after_ts = exclude_after_ts,
        since_date = opts.since_date or (link and link.reread_since or nil),
        since_exclusive = opts.since_exclusive,
        today = self.sync:today(),
        flush_stats = opts.flush_stats,
    })
end

function Skoob:syncKoreaderSummaryIfChanged(opts)
    opts = type(opts) == "table" and opts or {}
    if not self.settings:isConnected() or not self.settings:isEnabled("sync_koreader_status", true) then
        return nil
    end
    if self.digest == nil then
        return nil
    end
    local link = self:currentLink()
    if link == nil then
        return nil
    end

    local summary = Stats.readDocSummary(self.ui and self.ui.doc_settings)
    local timeout = opts.leaving and Api.LEAVING_TIMEOUT or nil
    local offline = not self:isOnline()
    local result = {}
    local link_dirty = false

    if summary.skoob_status ~= nil and summary.skoob_status ~= link.last_koreader_status then
        local status_ok = false
        if summary.skoob_status == "read" and link.status ~= "read" then
            local dates = self.settings:isEnabled("sync_reading_dates", true)
                and self:localReadingDates(self.digest, {
                    is_finished = true,
                    doc_summary = summary,
                    finished_before_session = self.opened_as_finished == true,
                    flush_stats = not opts.leaving,
                })
                or {}
            result.finished_res = self.sync:syncFinishedBook(self.digest, {
                started_at = dates.started_at,
                finished_at = dates.finished_at,
                mode = (link.status == "rereading") and "reread" or "sync",
                sync_dates = self.settings:isEnabled("sync_reading_dates", true),
                rating = summary.rating,
                offline = offline,
                timeout = timeout,
            })
            local st = result.finished_res and result.finished_res.state
            status_ok = (st == "sent" or st == "queued" or st == "unchanged")
            if status_ok then
                result.synced_finished = true
                self.interval_task = self:cancelTask(self.interval_task)
            end
        elseif summary.skoob_status == "abandoned" and link.status ~= "abandoned" then
            result.status_res = self.sync:setStatus(self.digest, "abandoned", {
                offline = offline,
                timeout = timeout,
            })
            local st = result.status_res and result.status_res.state
            status_ok = (st == "sent" or st == "queued" or st == "unchanged")
            if status_ok then
                self.interval_task = self:cancelTask(self.interval_task)
            end
        else
            status_ok = true
        end
        if status_ok then
            link = self.settings:getLink(self.digest) or link
            link.last_koreader_status = summary.skoob_status
            link_dirty = true
        end
    end

    if summary.rating ~= nil and summary.rating ~= link.last_koreader_rating then
        local rating_ok = true
        if summary.rating ~= tonumber(link.rating) then
            result.rating_res = self.sync:setRating(self.digest, summary.rating, {
                offline = offline,
                timeout = timeout,
            })
            local st = result.rating_res and result.rating_res.state
            rating_ok = (st == "sent" or st == "queued" or st == "unchanged")
            link = self.settings:getLink(self.digest) or link
        end
        if rating_ok then
            link.last_koreader_rating = summary.rating
            link_dirty = true
        end
    end

    if link_dirty then
        self.settings:setLink(self.digest, link)
    end
    return (result.synced_finished or result.status_res or result.rating_res) and result or nil
end

function Skoob:onReaderReady()
    self.digest = self:documentDigest()
    self.pages_turned = 0
    self.session_opened_at = os.time()
    self.doc_summary = Stats.readDocSummary(self.ui and self.ui.doc_settings)
    local pct = self:currentPercent()
    self.opened_as_finished = Stats.isBookFinished(self.doc_summary, pct)
    local link = self.digest ~= nil and self:currentLink() or nil
    self.position = Stats.newPositionTracker(pct, link and link.pages or nil)
    if self.digest ~= nil then
        if link ~= nil then
            local dirty = false
            if link.last_koreader_status == nil and self.doc_summary.skoob_status ~= nil then
                link.last_koreader_status = self.doc_summary.skoob_status
                dirty = true
            end
            if link.last_koreader_rating == nil and self.doc_summary.rating ~= nil then
                link.last_koreader_rating = self.doc_summary.rating
                dirty = true
            end
            if dirty then
                self.settings:setLink(self.digest, link)
            end
            if link.cover_filename then
                self:scheduleCoverDownload(link.edition_id, link.cover_filename)
            end
            local skip_auto = link.status == "read"
                or link.status == "abandoned"
                or (self.opened_as_finished and link.status ~= "rereading")
            if not skip_auto then
                self:scheduleIntervalSync()
            end
        end
    end
end

function Skoob:trackPageTurn()
    if not self:isReaderOpen() or self.digest == nil then
        return
    end
    if self.position ~= nil then
        self.position:observe(self:currentPercent())
    end
    if not self.settings:isConnected() or not self.settings:isEnabled("auto_sync", true) then
        return
    end
    local link = self:currentLink()
    if link == nil then
        return
    end
    if link.status == "read" or link.status == "abandoned" or (self.opened_as_finished and link.status ~= "rereading") then
        return
    end

    self.pages_turned = self.pages_turned + 1
    if self.pages_turned >= self.settings:pagesBeforePush() then
        self.pages_turned = 0
        self:schedulePush()
    end
end

function Skoob:onPageUpdate()
    self:trackPageTurn()
end

function Skoob:onPosUpdate()
    self:trackPageTurn()
end

function Skoob:stopLinkLogin()
    if self.link_login ~= nil then
        self.link_login:stop()
        self.link_login = nil
    end
    if self.link_login_widget ~= nil then
        local w = self.link_login_widget
        self.link_login_widget = nil
        w._skoob_handled = true
        pcall(function() UIManager:close(w) end)
    end
end

function Skoob:onExit()
    self:cancelAllTasks()
    self:stopLinkLogin()
end

function Skoob:onCloseWidget()
    self:cancelAllTasks()
    self:stopLinkLogin()
end

function Skoob:leaveQuietly()
    self:cancelAllTasks()
    self:stopLinkLogin()
    if self:isReaderOpen() and self.digest ~= nil and self.settings:isConnected() then
        if self.settings:isEnabled("auto_sync", true) and self:currentLink() ~= nil then
            self:syncCurrentBook({ silent = true, leaving = true })
        end
    end
end

function Skoob:onCloseDocument()
    self:leaveQuietly()
    self.digest = nil
    self.position = nil
    self.opened_as_finished = false
    self.session_opened_at = nil
    self.doc_summary = nil
end

function Skoob:onSuspend()
    self:leaveQuietly()
end

function Skoob:onRequestSuspend()
    self:leaveQuietly()
end

function Skoob:onResume()
    if self:isReaderOpen() then
        self:scheduleIntervalSync()
        self:flushOutboxQuietly()
    end
end

function Skoob:onRequestResume()
    self:onResume()
end

function Skoob:onEndOfBook()
    if not self.settings:isConnected() or not self.settings:isEnabled("finish_at_end", true) then
        return
    end
    if self.digest == nil then
        return
    end
    local link = self:currentLink()
    if link == nil then
        return
    end
    if link.status == "read" or link.status == "abandoned" then
        return
    end
    if self.opened_as_finished and link.status ~= "rereading" then
        return
    end

    local was_rereading = link.status == "rereading"
    local offline = not self:isOnline()
    self:syncCurrentBook({ silent = true, force = true, allow_regression = true, skip_finished_intercept = true })
    local res = self.sync:setStatus(self.digest, "read", {
        offline = offline,
    })

    if res.state == "sent" or res.state == "queued" then
        if self.settings:isEnabled("sync_reading_dates", true) then
            local dates = self:localReadingDates(self.digest, {
                is_finished = true,
                finished_before_session = false,
            })
            self.sync:syncReadingDates(self.digest, {
                started_at = dates.started_at,
                finished_at = dates.finished_at or self.sync:today(),
            }, {
                mode = was_rereading and "reread" or "sync",
                overwrite_existing = true,
                offline = offline,
            })
        end

        self.opened_as_finished = true
        self.interval_task = self:cancelTask(self.interval_task)
        local summary = Stats.readDocSummary(self.ui and self.ui.doc_settings)
        local target = (summary.rating ~= nil) and {
            edition_id = link.edition_id,
            title = link.title,
            rating = summary.rating,
            is_linked = true,
        } or nil
        self:showRatingDialog(res.state == "sent"
            and _("Book marked as Read! Rate it now?")
            or _("'Read' status saved offline. Rate it now?"), target)
    end
end

function Skoob:onNetworkConnected()
    self.api:clearBackoff()
    if self.covers and type(self.covers.clearFailed) == "function" then
        self.covers:clearFailed()
    end
    self:flushOutboxQuietly()
    if self:isReaderOpen() and self.digest ~= nil and self:currentLink() ~= nil then
        if self.settings:isEnabled("auto_sync", true) then
            self:syncCurrentBook({ silent = true })
        end
    end
end

function Skoob:onSkoobOpenPanel()
    self:showPanel()
end

function Skoob:onSkoobOpenShelf()
    self:showBookshelf("reading", 1)
end

function Skoob:onSkoobOpenProfile()
    self:showProfile()
end

function Skoob:onSkoobSyncNow()
    self:syncCurrentBook({ force = true })
end

function Skoob:onSkoobLinkBook()
    self:showSearchDialog()
end

function Skoob:onSkoobSetStatus()
    self:showStatusDialog()
end

function Skoob:refreshStats(force)
    if not self.settings:isConnected() then
        return nil
    end

    local cached = self.settings:statsCache()
    local now = os.time()
    if not force and cached ~= nil and (now - (tonumber(cached.fetched_at) or 0)) < STATS_TTL_SECONDS then
        return cached
    end

    if not self:isOnline() then
        return cached
    end

    local year = tonumber(os.date("%Y", now))
    local stats_data = self.api:getStatistics(year)
    local goal_data = self.api:getReadingGoal(year)

    local next_cache = cached or {}
    next_cache.year = year

    if type(stats_data) == "table" then
        if stats_data.current_year then
            next_cache.year = stats_data.current_year
        end
        if type(stats_data.pagemeter) == "table" then
            next_cache.pages_read = stats_data.pagemeter.value
            next_cache.pages_info = stats_data.pagemeter.info
        end
        if type(stats_data.daily_streak) == "table" then
            next_cache.streak = stats_data.daily_streak.value
            next_cache.streak_info = stats_data.daily_streak.info
        end
        if type(stats_data.average_rating) == "table" then
            next_cache.average_rating = stats_data.average_rating.value
            next_cache.average_rating_info = stats_data.average_rating.info
        end
        if type(stats_data.reading_rhythm) == "table" then
            local rv = stats_data.reading_rhythm.value
            local rd = stats_data.reading_rhythm.value_description
            local ri = stats_data.reading_rhythm.info
            local txt = trim((rv and tostring(rv) or "") .. " " .. (rd and tostring(rd) or ""))
            if ri and tostring(ri) ~= "" then
                txt = txt ~= "" and (txt .. " • " .. tostring(ri)) or tostring(ri)
            end
            next_cache.reading_rhythm = txt
        end
        if type(stats_data.month_reads) == "table" and type(stats_data.month_reads.items) == "table" then
            next_cache.month_reads = stats_data.month_reads.items
        end
        if type(stats_data.ratings) == "table" and stats_data.ratings.first_value ~= nil then
            next_cache.ratings_count = tonumber(stats_data.ratings.first_value) or stats_data.ratings.first_value
        end
        if type(stats_data.reviews) == "table" and stats_data.reviews.first_value ~= nil then
            next_cache.reviews_count = tonumber(stats_data.reviews.first_value) or stats_data.reviews.first_value
        end
        local genres = {}
        if type(stats_data.most_read_genres) == "table" and type(stats_data.most_read_genres.items) == "table" then
            for _i, entry in ipairs(stats_data.most_read_genres.items) do
                if type(entry) == "table" and #genres < 3 then
                    local gtitle = entry.title or entry.name
                    if type(gtitle) == "string" and gtitle ~= "" then
                        genres[#genres + 1] = {
                            title = gtitle,
                            count = tonumber(entry.count),
                            percentage = tonumber(entry.percentage),
                        }
                    end
                end
            end
        end
        next_cache.most_read_genres = genres
    end

    if type(goal_data) == "table" and type(goal_data.reading_goal) == "table" then
        local g = goal_data.reading_goal
        next_cache.goal_pct = g.percentage
        next_cache.goal_books = g.books_read
        next_cache.goal_read_pages = g.read_pages
        next_cache.goal_total_pages = g.total_pages
        next_cache.goal_current_pace = g.current_pace
        next_cache.goal_ideal_pace = g.ideal_pace
    end

    if type(stats_data) == "table" or type(goal_data) == "table" then
        next_cache.fetched_at = now
        self.settings:setStatsCache(next_cache)
    end

    return next_cache
end

function Skoob:progressSummary(link, percent)
    local ptype, pval = Sync.computeProgress(self.settings:progressMode(), percent, link and link.pages)
    local pct = math.floor(math.max(0, math.min(1, tonumber(percent) or 0)) * 100 + 0.5)
    if ptype == "pages" and link and tonumber(link.pages) and tonumber(link.pages) > 0 then
        return T(_("%1 of %2 pages • %3%"), tostring(pval), tostring(math.floor(tonumber(link.pages))), tostring(pct))
    end
    return T(_("%1% complete"), tostring(pct))
end

function Skoob:performDisconnect()
    local links = self.settings:links()
    for _dg, link in pairs(links) do
        if type(link) == "table" and link.metadata_backup then
            Metadata.cleanupBackup(link.metadata_backup)
        end
    end
    self:stopLinkLogin()
    self.settings:disconnect()
    self.auth_notified = false
    self._quote_backfill_prompting = nil
    self.shelf_state.items = {}
    self.shelf_state.page = 1
    self.shelf_state.total_pages = 1
    self.shelf_state.search_term = nil
    self.shelf_state.loading_more = false
    self.shelf_state.offline = false
    self.shelf_state.error = nil
    self.search_state.items = {}
    self.search_state.query = ""
    self.search_state.offline = false
    self.search_state.error = nil
    self:cancelAllTasks()
    self:notify(_("Disconnected from Skoob."), 3)
    if self.active_hub then
        self.active_hub:cancelCoverQueue()
        self.active_hub:update({
            connected = false,
            user = {},
            avatar_path = nil,
            stats = nil,
            shelf = { items = {}, page = 1, total_pages = 1, search_term = nil, loading_more = false, offline = false, error = nil },
            search = { items = {}, query = "", offline = false, error = nil },
            page_stack = {},
            outbox = {},
            pending_count = 0,
        })
    end
end

function Skoob:unlinkCurrentBook(confirmed)
    if self.digest == nil then
        return
    end
    local link = self.settings:getLink(self.digest)
    if type(link) == "table" and link.metadata_backup and confirmed ~= true then
        UIManager:show(ConfirmBox:new({
            text = _("Unlink this book? Stored original metadata backup will be removed."),
            ok_text = _("Unlink"),
            cancel_text = _("Cancel"),
            ok_callback = function()
                self:unlinkCurrentBook(true)
            end,
        }))
        return
    end
    local unlinked_edition = link and tonumber(link.edition_id) or nil
    if type(link) == "table" and link.metadata_backup then
        Metadata.cleanupBackup(link.metadata_backup)
    end
    self.settings:setLink(self.digest, nil)
    if self.active_hub then
        local top = self.active_hub:currentPage()
        if top and top.name == "book_detail" and type(top.data) == "table" and top.data.book
            and tonumber(top.data.book.edition_id) == unlinked_edition then
            top.data.is_linked = false
            top.data.can_link = true
            top.data.can_manage_metadata = false
            top.data.metadata_applied = false
        end
        self.active_hub:refresh()
    end
    self:notify(_("Book unlinked."), 2)
end

function Skoob:buildSettingsRows(on_change)
    local mode = self.settings:progressMode()
    local auto_sync = self.settings:isEnabled("auto_sync", true)
    local finish_end = self.settings:isEnabled("finish_at_end", true)
    local interval = self.settings:syncIntervalMinutes()
    local shelf_view = self.settings:shelfView()

    local rows = {
        {
            key = "progress_mode",
            kind = "choice",
            label = _("Progress format"),
            value_label = mode == "pages" and _("Pages") or "%",
            on_tap = function()
                self.settings:setProgressMode(mode == "pages" and "percentage" or "pages")
                if on_change then on_change() end
            end,
        },
        {
            key = "auto_sync",
            kind = "toggle",
            label = _("Auto-sync"),
            value_bool = auto_sync,
            on_tap = function()
                local next_val = self.settings:toggle("auto_sync", true)
                if not next_val then
                    self.push_task = self:cancelTask(self.push_task)
                end
                self:scheduleIntervalSync()
                if on_change then on_change() end
            end,
        },
        {
            key = "finish_at_end",
            kind = "toggle",
            label = _("Mark as 'Read' at end"),
            value_bool = finish_end,
            on_tap = function()
                self.settings:toggle("finish_at_end", true)
                if on_change then on_change() end
            end,
        },
        {
            key = "sync_reading_dates",
            kind = "toggle",
            label = _("Sync reading dates"),
            value_bool = self.settings:isEnabled("sync_reading_dates", true),
            on_tap = function()
                self.settings:toggle("sync_reading_dates", true)
                if on_change then on_change() end
            end,
        },
        {
            key = "sync_koreader_status",
            kind = "toggle",
            label = _("Sync KOReader status & rating"),
            value_bool = self.settings:isEnabled("sync_koreader_status", true),
            on_tap = function()
                self.settings:toggle("sync_koreader_status", true)
                if on_change then on_change() end
            end,
        },
        {
            key = "auto_sync_quotes",
            kind = "toggle",
            label = _("Auto-send highlights as quotes"),
            value_bool = self.settings:isEnabled("auto_sync_quotes", false),
            on_tap = function()
                self.settings:toggle("auto_sync_quotes", false)
                if on_change then on_change() end
            end,
        },
        {
            key = "quote_include_location",
            kind = "toggle",
            label = _("Include page/chapter in quotes"),
            value_bool = self.settings:isEnabled("quote_include_location", false),
            on_tap = function()
                self.settings:toggle("quote_include_location", false)
                if on_change then on_change() end
            end,
        },
        {
            key = "default_quote_color",
            kind = "choice",
            label = _("Default quote color"),
            value_label = Quotes.colorLabel(self.settings:defaultQuoteColor()),
            on_tap = function()
                local cur = self.settings:defaultQuoteColor()
                local next_hex = Quotes.COLORS[1].hex
                for i, c in ipairs(Quotes.COLORS) do
                    if c.hex:upper() == cur:upper() then
                        next_hex = Quotes.COLORS[(i % #Quotes.COLORS) + 1].hex
                        break
                    end
                end
                self.settings:setDefaultQuoteColor(next_hex)
                if on_change then on_change() end
            end,
        },
        {
            key = "sync_interval",
            kind = "choice",
            label = _("Sync interval"),
            value_label = interval == 0 and _("Disabled") or (tostring(interval) .. "m"),
            on_tap = function()
                local next_val = SYNC_INTERVALS[1]
                for i, v in ipairs(SYNC_INTERVALS) do
                    if v == interval then
                        next_val = SYNC_INTERVALS[(i % #SYNC_INTERVALS) + 1]
                        break
                    end
                end
                self.settings:setSyncIntervalMinutes(next_val)
                self:scheduleIntervalSync()
                if on_change then on_change() end
            end,
        },
        {
            key = "shelf_view",
            kind = "choice",
            label = _("Default shelf view"),
            value_label = shelf_view == "grid" and _("Grid") or _("List"),
            on_tap = function()
                local next_view = shelf_view == "grid" and "list" or "grid"
                self.settings:setShelfView(next_view)
                self.shelf_state.view_mode = next_view
                if on_change then on_change() end
            end,
        },
        {
            key = "metadata_sync_mode",
            kind = "choice",
            label = _("Update book metadata"),
            value_label = metadataSyncModeLabel(self.settings:metadataSyncMode()),
            on_tap = function()
                local current = self.settings:metadataSyncMode()
                local next_mode = METADATA_SYNC_MODES[1]
                for i, v in ipairs(METADATA_SYNC_MODES) do
                    if v == current then
                        next_mode = METADATA_SYNC_MODES[(i % #METADATA_SYNC_MODES) + 1]
                        break
                    end
                end
                self.settings:setMetadataSyncMode(next_mode)
                if on_change then on_change() end
            end,
        },
        {
            key = "zlibrary_enabled",
            kind = "toggle",
            label = _("Z-Library integration"),
            value_bool = self.settings:isEnabled("zlibrary_enabled", false),
            on_tap = function()
                local currently_on = self.settings:isEnabled("zlibrary_enabled", false)
                if not currently_on and not SkoobZlib.isInstalled(self.ui) then
                    self:notify(_("Z-Library plugin not detected. Install and enable zlibrary.koplugin first."), 4)
                    return
                end
                self.settings:set("zlibrary_enabled", not currently_on)
                if on_change then on_change() end
            end,
        },
    }
    if self.settings:isEnabled("zlibrary_enabled", false) then
        local zmode = self.settings:zlibraryMode()
        rows[#rows + 1] = {
            key = "zlibrary_mode",
            kind = "choice",
            label = _("Z-Library action"),
            value_label = zmode == "download" and _("Auto-download") or _("Search results"),
            on_tap = function()
                self.settings:setZlibraryMode(zmode == "search" and "download" or "search")
                if on_change then on_change() end
            end,
        }
    end
    if self.settings:isConnected() then
        rows[#rows + 1] = {
            key = "disconnect",
            kind = "action",
            danger = true,
            label = _("Disconnect"),
            on_tap = function()
                UIManager:show(ConfirmBox:new({
                    text = _("Disconnect from Skoob and clear tokens, links, and offline queue?"),
                    ok_text = _("Disconnect"),
                    cancel_text = _("Cancel"),
                    ok_callback = function()
                        self:performDisconnect()
                    end,
                }))
            end,
        }
    end
    return rows
end

local function shallowCopy(tbl)
    local out = {}
    for k, v in pairs(tbl or {}) do
        out[k] = v
    end
    return out
end

function Skoob:openHub(opts)
    opts = opts or {}
    local connected = self.settings:isConnected()
    local user = self.settings:user() or {}
    local outbox = self.settings:outbox()
    local avatar_path = (user.id and self.covers:cachedAvatarPath(user.id)) or nil
    local stats = connected and self.settings:statsCache() or nil
    local active_tab = opts.tab or (self.active_hub and self.active_hub.active_tab) or "shelf"
    local can_link = self.digest ~= nil
    self.shelf_state.view_mode = self.settings:shelfView()
    self.shelf_state.can_link = can_link
    self.search_state.can_link = can_link

    local old_hub = self.active_hub
    if old_hub then
        pcall(function() old_hub:cancelCoverQueue() end)
    end

    local hub
    hub = SkoobHub:new({
        connected = connected,
        user_label = self:userLabel(),
        user = user,
        avatar_path = avatar_path,
        stats = stats,
        profile_offline = opts.profile_offline == true,
        outbox = outbox,
        pending_count = #outbox,
        active_tab = active_tab,
        page_stack = opts.page_stack or {},
        return_to_reader = opts.return_to_reader == true,
        shelf = shallowCopy(self.shelf_state),
        search = shallowCopy(self.search_state),
        settings_rows = self:buildSettingsRows(function()
            if self.active_hub == hub then
                local top = hub:currentPage()
                if top and top.name == "settings" then
                    top.data.rows = self:buildSettingsRows(top.data.on_change)
                end
                hub:update({
                    settings_rows = self:buildSettingsRows(),
                    shelf = { view_mode = self.settings:shelfView() },
                })
            end
        end),
        status_label_fn = statusLabel,
        get_cover_fn = function(book)
            return book.edition_id and self.covers:cachedPath(book.edition_id) or nil
        end,
        get_progress_fn = function(book)
            return self:linkedProgressForEdition(book.edition_id)
        end,
        download_cover_fn = function(edition_id, cover_url)
            if not self:isOnline() then
                return false, "offline"
            end
            if not Covers.isAllowedUrl(cover_url) then
                return false
            end
            return self.covers:download(edition_id, cover_url) ~= nil
        end,
        on_tab_change = function(tab_id)
            local is_conn = self.settings:isConnected()
            if tab_id == "shelf" and is_conn and #self.shelf_state.items == 0 then
                self:loadBookshelfPage(self.shelf_state.filter, 1, self.shelf_state.search_term, false)
            elseif tab_id == "profile" and is_conn then
                self:refreshHubProfile(false)
            elseif tab_id == "queue" then
                local ob = self.settings:outbox()
                hub:update({ outbox = ob, pending_count = #ob })
            end
        end,
        on_header_menu = function()
            local acts = {}
            if self.settings:isConnected() then
                acts[#acts + 1] = {
                    id = "refresh",
                    label = _("Refresh"),
                    icon = "sync",
                    callback = function()
                        if hub.active_tab == "profile" then
                            self:refreshHubProfile(true)
                        else
                            self:loadBookshelfPage(self.shelf_state.filter, 1, self.shelf_state.search_term, false)
                        end
                    end,
                }
            end
            if self.settings:isConnected() and self:isReaderOpen() and self.digest ~= nil and self:currentLink() ~= nil then
                acts[#acts + 1] = {
                    id = "change_link",
                    label = _("Change linked edition"),
                    icon = "link",
                    callback = function()
                        self:showSearchDialog()
                    end,
                }
                acts[#acts + 1] = {
                    id = "unlink",
                    label = _("Unlink this book"),
                    icon = "close",
                    callback = function()
                        self:unlinkCurrentBook()
                    end,
                }
            end
            acts[#acts + 1] = {
                id = "settings",
                label = _("Settings"),
                icon = "settings",
                callback = function()
                    self:showSettingsDialog()
                end,
            }
            if not self.settings:isConnected() then
                acts[#acts + 1] = {
                    id = "login",
                    label = _("Sign in to Skoob"),
                    icon = "profile",
                    callback = function() self:showLoginDialog() end,
                }
            end
            acts[#acts + 1] = {
                id = "close",
                label = _("Close Skoob"),
                icon = "close",
                callback = function()
                    hub:onClose()
                end,
            }
            UIManager:show(Dialogs.ActionsSheet:new({ title = "Skoob", actions = acts }))
        end,
        on_shelf_filter_prompt = function()
            local filters = {
                { key = "reading", label = _("Reading") },
                { key = "want_to_read", label = _("Want to read") },
                { key = "read", label = _("Read (plural)") },
                { key = "rereading", label = _("Rereading") },
                { key = "abandoned", label = _("Abandoned") },
                { key = "all", label = _("All") },
            }
            UIManager:show(Dialogs.ShelfFilterSheet:new({
                filters = filters,
                active_filter = self.shelf_state.filter,
                on_select = function(key)
                    self:loadBookshelfPage(key, 1, self.shelf_state.search_term, false)
                end,
            }))
        end,
        on_shelf_sort_prompt = function()
            UIManager:show(Dialogs.SortSheet:new({
                options = {
                    { key = "default", label = _("Default order") },
                    { key = "title", label = _("Title") },
                    { key = "author", label = _("Author") },
                    { key = "rating", label = _("Rating") },
                    { key = "pages", label = _("Pages") },
                },
                active_sort = self.shelf_state.sort,
                on_select = function(key)
                    self.shelf_state.sort = key
                    hub:update({ shelf = { sort = key, reset_scroll = false } })
                end,
            }))
        end,
        on_shelf_toggle_view = function(next_mode)
            self.settings:setShelfView(next_mode)
            self.shelf_state.view_mode = next_mode
            hub:update({ shelf = { view_mode = next_mode, reset_scroll = true } })
        end,
        on_shelf_search = function()
            self:showShelfSearchDialog(self.shelf_state.filter)
        end,
        on_shelf_clear_search = function()
            self:loadBookshelfPage(self.shelf_state.filter, 1, nil, false)
        end,
        on_shelf_retry = function()
            self:loadBookshelfPage(self.shelf_state.filter, 1, self.shelf_state.search_term, false)
        end,
        on_shelf_load_more = function()
            if self.shelf_state.loading_more then
                return
            end
            if not self:isOnline() then
                return
            end
            local next_page = (tonumber(self.shelf_state.page) or 1) + 1
            if next_page > (tonumber(self.shelf_state.total_pages) or 1) then
                return
            end
            local req_filter = self.shelf_state.filter
            local req_search = self.shelf_state.search_term
            self.shelf_state.loading_more = true
            self.load_more_task = self:cancelTask(self.load_more_task)
            self.load_more_task = function()
                self.load_more_task = nil
                if not self.settings:isConnected() then
                    self.shelf_state.loading_more = false
                    return
                end
                if self.shelf_state.filter ~= req_filter or self.shelf_state.search_term ~= req_search then
                    self.shelf_state.loading_more = false
                    return
                end
                self:loadBookshelfPage(req_filter, next_page, req_search, true)
            end
            UIManager:scheduleIn(0.01, self.load_more_task)
        end,
        on_shelf_book_tap = function(book)
            self:showBookDetail(book)
        end,
        on_shelf_book_hold = function(book)
            self:showShelfBookActions(book)
        end,
        on_search_prompt = function()
            self:showSearchDialog()
        end,
        on_search_select = function(book)
            self:showBookDetail(book)
        end,
        on_search_link = function(book)
            self:linkBook(book, {
                skip_metadata_prompt = true,
                skip_finished_prompt = true,
                on_linked = function()
                    local ob = self.settings:outbox()
                    hub:update({ outbox = ob, pending_count = #ob })
                    self:showBookDetail(book, { trigger_metadata_sync = true })
                end,
            })
        end,
        on_profile_refresh = function()
            self:refreshHubProfile(true)
        end,
        on_queue_flush = function()
            self:showFlushOutbox()
            local ob = self.settings:outbox()
            hub:update({ outbox = ob, pending_count = #ob })
        end,
        on_login = function()
            self:showLoginDialog()
        end,
        on_open_settings = function()
            self:showSettingsDialog()
        end,
        on_top_swipe = function(ges)
            local menu = self.ui and self.ui.menu
            if type(menu) == "table" and type(menu.onSwipeShowMenu) == "function" then
                local ok, handled = pcall(menu.onSwipeShowMenu, menu, ges)
                if ok and handled then
                    return true
                end
            end
            return false
        end,
        on_close = opts.on_close,
        on_widget_closed = function(closed)
            if self.active_hub == closed then
                self.active_hub = nil
            end
        end,
    })

    self.active_hub = hub
    if old_hub then
        UIManager:close(old_hub)
    end
    UIManager:show(hub)
    if opts.enqueue_covers ~= false then
        if active_tab == "shelf" and #(self.shelf_state.items or {}) > 0 then
            hub:enqueueMissingCovers(self.shelf_state.items)
        elseif active_tab == "search" and #(self.search_state.items or {}) > 0 then
            hub:enqueueMissingCovers(self.search_state.items)
        end
    end
    return hub
end

function Skoob:loadBookshelfPage(filter, page, search_term, append)
    if not self.settings:isConnected() then
        return false
    end
    if not append then
        self.load_more_task = self:cancelTask(self.load_more_task)
    end
    local shelf_filter = filter or "reading"
    local shelf_page = page or 1
    self.shelf_state.filter = shelf_filter
    self.shelf_state.search_term = search_term

    if not self:isOnline() then
        self.shelf_state.offline = true
        self.shelf_state.error = nil
        self.shelf_state.loading_more = false
        if self.active_hub then
            self.active_hub:update({
                shelf = {
                    filter = shelf_filter,
                    search_term = search_term,
                    offline = true,
                    error = nil,
                    loading_more = false,
                    reset_scroll = not append,
                },
            })
        end
        return false
    end

    local res, status, err
    if append then
        res, status, err = self.api:getBookshelf(shelf_filter, shelf_page, SkoobHub.SHELF_LIMIT, "all", search_term, "title")
    else
        res, status, err = Dialogs.withLoading(_("Loading bookshelf…"), function()
            return self.api:getBookshelf(shelf_filter, shelf_page, SkoobHub.SHELF_LIMIT, "all", search_term, "title")
        end)
    end
    self.shelf_state.loading_more = false

    if res == nil then
        self.shelf_state.offline = false
        self.shelf_state.error = tostring(err or status or _("error"))
        if self.active_hub then
            self.active_hub:update({
                shelf = {
                    filter = shelf_filter,
                    search_term = search_term,
                    offline = false,
                    error = self.shelf_state.error,
                    loading_more = false,
                    reset_scroll = false,
                },
            })
        end
        return false
    end

    local fetched = type(res.items) == "table" and res.items or {}
    local merged
    if append and type(self.shelf_state.items) == "table" then
        merged = {}
        for i, item in ipairs(self.shelf_state.items) do
            merged[i] = item
        end
        for _i, item in ipairs(fetched) do
            merged[#merged + 1] = item
        end
    else
        merged = fetched
    end

    self.shelf_state.items = merged
    self.shelf_state.page = shelf_page
    self.shelf_state.total_pages = tonumber(res.total_pages) or 1
    self.shelf_state.offline = false
    self.shelf_state.error = nil

    if self.active_hub then
        self.active_hub._load_more_requested_page = nil
        self.active_hub:update({
            shelf = {
                filter = shelf_filter,
                search_term = search_term,
                items = merged,
                page = shelf_page,
                total_pages = self.shelf_state.total_pages,
                offline = false,
                error = nil,
                loading_more = false,
                reset_scroll = not append,
            },
        })
        self.active_hub:enqueueMissingCovers(fetched)
    end
    return true
end

function Skoob:refreshHubProfile(force)
    local user = self.settings:user() or {}
    local stats = self.settings:statsCache()
    local offline = not self:isOnline()

    if not offline and (force or stats == nil or stats.month_reads == nil or stats.most_read_genres == nil) then
        stats = Dialogs.withLoading(_("Loading profile…"), function()
            if force or user.photo_filename == nil then
                local me = self.api:getMe()
                if type(me) == "table" then
                    user = {
                        id = me.id and tostring(me.id) or user.id,
                        name = me.name or user.name,
                        username = me.username or user.username,
                        photo_filename = me.photo_filename or user.photo_filename,
                        bio = me.bio or me.about or user.bio,
                    }
                    self.settings:setUser(user)
                end
            end
            if user.id and Covers.isAllowedUrl(user.photo_filename) and self.covers:cachedAvatarPath(user.id) == nil then
                self.covers:downloadAvatar(user.id, user.photo_filename)
            end
            return self:refreshStats(force)
        end)
    else
        stats = self:refreshStats(false)
    end

    local avatar_path = user.id and self.covers:cachedAvatarPath(user.id) or nil
    if self.active_hub then
        self.active_hub:update({
            user = user,
            avatar_path = avatar_path,
            stats = stats,
            profile_offline = offline and stats == nil,
        })
    end
    return stats, user, avatar_path, offline and stats == nil
end

function Skoob:showShelfBookActions(book)
    if not book or not book.edition_id then
        return
    end
    local edition_id = tonumber(book.edition_id)
    local cur_link = self:currentLink()
    local is_linked = cur_link ~= nil and tonumber(cur_link.edition_id) == edition_id
    local _matched_digest, matched_link = self:findLinkByEdition(edition_id)
    local can_open_book = (not is_linked) and matched_link ~= nil
        and type(matched_link.doc_path) == "string" and matched_link.doc_path ~= ""
    local actions = {}
    if can_open_book then
        actions[#actions + 1] = {
            id = "open_book",
            label = _("Read book"),
            icon = "detail",
            callback = function() self:openLinkedBook(edition_id) end,
        }
    end
    actions[#actions + 1] = {
        id = "details",
        label = _("Details"),
        icon = "detail",
        callback = function() self:showBookDetail(book) end,
    }
    actions[#actions + 1] = {
        id = "status",
        label = _("Status"),
        icon = "status",
        callback = function()
                self:showStatusDialog({
                    edition_id = edition_id,
                    title = book.title,
                    status = book.status,
                    is_linked = is_linked,
                }, function(result)
                    if result and result.ok and result.status then
                        book.status = result.status
                        for _i, item in ipairs(self.shelf_state.items or {}) do
                            if tonumber(item.edition_id) == edition_id then
                                item.status = result.status
                            end
                        end
                    end
                    if self.active_hub then self.active_hub:refresh() end
                end)
            end,
    }
    actions[#actions + 1] = {
        id = "rate",
        label = _("Rate"),
        icon = "star",
        callback = function()
                self:showRatingDialog(nil, {
                    edition_id = edition_id,
                    title = book.title,
                    rating = book.rating,
                    is_linked = is_linked,
                }, function(result)
                    if result and result.ok and result.rating ~= nil then
                        book.rating = result.rating
                        for _i, item in ipairs(self.shelf_state.items or {}) do
                            if tonumber(item.edition_id) == edition_id then
                                item.rating = result.rating
                            end
                        end
                    end
                    if self.active_hub then self.active_hub:refresh() end
                end)
            end,
    }
    if is_linked then
        actions[#actions + 1] = {
            id = "dates",
            label = _("Reading dates"),
            icon = "clock",
            callback = function()
                self:showReadingDatesDialog({
                    edition_id = edition_id,
                    title = book.title,
                    is_linked = true,
                }, function()
                    if self.active_hub then self.active_hub:refresh() end
                end)
            end,
        }
        actions[#actions + 1] = {
            id = "comment",
            label = _("Comment"),
            icon = "comment",
            callback = function() self:showCommentUpdateDialog() end,
        }
        actions[#actions + 1] = {
            id = "sync",
            label = _("Sync now"),
            icon = "sync",
            callback = function()
                self:syncCurrentBook({ force = true })
                if self.active_hub then self.active_hub:refresh() end
            end,
        }
    else
        actions[#actions + 1] = {
            id = "dates",
            label = _("Reading dates"),
            icon = "clock",
            callback = function()
                self:showReadingDatesDialog({
                    edition_id = edition_id,
                    title = book.title,
                    is_linked = false,
                }, function()
                    if self.active_hub then self.active_hub:refresh() end
                end)
            end,
        }
        if self.digest ~= nil then
            actions[#actions + 1] = {
                id = "link",
                label = cur_link ~= nil and _("Change linked edition") or _("Link this edition"),
                icon = "link",
                callback = function()
                    self:linkBook(book, {
                        on_linked = function()
                            if self.active_hub then self.active_hub:refresh() end
                        end,
                    })
                end,
            }
        end
    end
    UIManager:show(Dialogs.BookContextSheet:new({
        book = book,
        cover_path = self.covers:cachedPath(edition_id),
        status_label = statusLabel(book.status),
        actions = actions,
    }))
end

function Skoob:showPanel(force_stats)
    local in_reader = self:isReaderOpen() and self.digest ~= nil
    if not in_reader then
        self:openHub({ tab = "shelf" })
        if self.settings:isConnected() then
            self:loadBookshelfPage(self.shelf_state.filter or "reading", 1, self.shelf_state.search_term, false)
        end
        return
    end

    local connected = self.settings:isConnected()
    local link = self:currentLink()
    local props = self:docProps()
    local percent = self:currentPercent() or 0

    local cover_path = nil
    local cover_image = nil
    if link ~= nil and link.edition_id ~= nil then
        cover_path = self.covers:cachedPath(link.edition_id)
        if cover_path == nil and link.cover_filename then
            self:scheduleCoverDownload(link.edition_id, link.cover_filename)
        end
    end
    if cover_path == nil then
        cover_image = self.covers:localCoverImage(self.ui)
    end

    local popup = SkoobPopup:new({
        connected = connected,
        user_label = self:userLabel(),
        link = link,
        doc_title = props.title,
        doc_author = props.author,
        status_label = link and statusLabel(link.status) or nil,
        percent = percent,
        progress_summary = link and self:progressSummary(link, percent) or nil,
        cover_path = cover_path,
        cover_image = cover_image,
        pending_count = #self.settings:outbox(),
        on_login = function() self:showLoginDialog() end,
        on_sync = function()
            local res = self:syncCurrentBook({ force = true, defer_notify = true })
            if not (res and (res.state == "regressed" or res.state == "prompted_finished")) then
                self:showPanel(false)
            end
            if res and res._notify_text then
                self:notify(res._notify_text, res._notify_timeout)
            end
        end,
        on_comment = function()
            self:showCommentUpdateDialog(function() self:showPanel(false) end)
        end,
        on_status = function()
            self:showStatusDialog(nil, function() self:showPanel(false) end)
        end,
        on_rate = function()
            self:showRatingDialog(nil, nil, function() self:showPanel(false) end)
        end,
        on_details = link and function()
            self:showBookDetail(link, { direct_from_reader = true })
        end or nil,
        on_link = function()
            self:openHub({ tab = "search" })
            self:showSearchDialog()
        end,
        on_open_hub = function()
            self:openHub({ tab = "shelf" })
            if self.settings:isConnected() then
                self:loadBookshelfPage(self.shelf_state.filter or "reading", 1, self.shelf_state.search_term, false)
            end
        end,
    })
    UIManager:show(popup)
end

function Skoob:showProfile(force, return_fn)
    if not self.settings:isConnected() then
        self:openHub({ tab = "shelf", on_close = return_fn })
        return
    end
    local hub = self.active_hub
    if hub == nil then
        hub = self:openHub({ tab = "profile", on_close = return_fn })
    else
        if type(hub.switchTab) == "function" then
            hub:switchTab("profile")
        else
            hub.page_stack = {}
            hub.return_to_reader = false
            hub.active_tab = "profile"
        end
    end
    self:refreshHubProfile(force)
end

function Skoob:syncCurrentBook(opts)
    opts = opts or {}
    local function finishNotify(res, text, timeout)
        if opts.silent then
            return res
        end
        if opts.defer_notify then
            res._notify_text = text
            res._notify_timeout = timeout or 3
        else
            self:notify(text, timeout or 3)
        end
        return res
    end

    if not self.settings:isConnected() then
        return finishNotify({ state = "disconnected" }, _("Connect your Skoob account first."), 3)
    end
    local link = self.digest ~= nil and self:currentLink() or nil
    if self.digest == nil or link == nil then
        return finishNotify({ state = "unlinked" }, _("Link this book to a Skoob edition before syncing."), 3)
    end

    local raw_percent = self:currentPercent()
    local percent = raw_percent
    local is_auto = opts.silent == true and not opts.force
    local has_comment = type(opts.text) == "string" and trim(opts.text) ~= ""
    local timeout = opts.leaving and Api.LEAVING_TIMEOUT or nil
    local online = self:isOnline()

    if is_auto then
        local summary_res = self:syncKoreaderSummaryIfChanged({ silent = true, leaving = opts.leaving })
        if summary_res and summary_res.synced_finished then
            return { state = "synced_finished", summary_res = summary_res }
        end
        link = self:currentLink() or link
        if link.status == "read" or link.status == "abandoned" or (self.opened_as_finished and link.status ~= "rereading") then
            return { state = "skipped_finished", status = link.status }
        end
        if self.position ~= nil then
            percent = self.position:confirmedPercent() or raw_percent
        end
    end

    if percent == nil then
        return finishNotify({ state = "no_progress" }, _("Could not read current book progress."), 3)
    end

    if not opts.silent and not has_comment and not opts.skip_finished_intercept then
        self:syncKoreaderSummaryIfChanged({ silent = true })
        link = self:currentLink() or link
        local doc_summary = Stats.readDocSummary(self.ui and self.ui.doc_settings)
        if Stats.isBookFinished(doc_summary, percent) and link.status ~= "rereading" then
            if link.status ~= "read" then
                self:promptFinishedBookSync(link)
                return { state = "prompted_finished" }
            end
            if self.settings:isEnabled("sync_reading_dates", true) then
                local dates = self:localReadingDates(self.digest, {
                    is_finished = true,
                    doc_summary = doc_summary,
                    finished_before_session = true,
                })
                local has_local = dates.started_at ~= nil or dates.finished_at ~= nil
                local differs = has_local and (dates.started_at ~= link.started_at or dates.finished_at ~= link.finished_at)
                if differs then
                    local d_res = self.sync:syncReadingDates(self.digest, {
                        started_at = dates.started_at,
                        finished_at = dates.finished_at,
                    }, {
                        mode = "sync",
                        overwrite_existing = false,
                        offline = not online,
                        timeout = timeout,
                    })
                    if d_res.state == "sent" or d_res.state == "queued" then
                        local range_txt = Stats.formatRange(dates.started_at, dates.finished_at) or ""
                        return finishNotify(d_res, d_res.state == "sent"
                            and T(_("Reading dates synced: %1."), range_txt)
                            or T(_("Reading dates saved offline: %1."), range_txt), 3)
                    end
                end
            end
            return finishNotify({ state = "skipped_finished", status = "read" },
                _("Book already marked as Read on Skoob. Change status to Rereading to sync progress again."), 4)
        end
    end

    local flush_info = nil
    if online and not opts.leaving then
        flush_info = self.sync:flushOutbox({ timeout = timeout })
    end

    local res = self.sync:pushProgress(self.digest, percent, {
        force = opts.force,
        auto = is_auto,
        allow_regression = opts.allow_regression,
        text = opts.text,
        is_spoiler = opts.is_spoiler,
        offline = not online,
        timeout = timeout,
        api_options = opts.leaving and { skip_history_lookup = true } or nil,
    })

    if res.state == "sent" and not opts.leaving then
        if not is_auto and self.position ~= nil then
            self.position:settle(percent)
        end
        local updated_link = self:currentLink() or link
        if online and self.settings:isEnabled("sync_reading_dates", true) and not updated_link.started_at_synced then
            local local_dates = self:localReadingDates(self.digest, { is_finished = false })
            if local_dates.started_at and local_dates.started_at < self.sync:today() then
                self.sync:syncReadingDates(self.digest, {
                    started_at = local_dates.started_at,
                }, {
                    mode = updated_link.status == "rereading" and "reread" or "sync",
                    overwrite_existing = false,
                    offline = false,
                })
            end
        end
    end

    if not opts.leaving and self.settings:isEnabled("auto_sync_quotes", false)
        and (res.state == "sent" or res.state == "unchanged" or res.state == "queued") then
        self:autoSyncQuotesIfEnabled(self.digest, { silent = opts.silent, online = online })
    end

    if opts.silent then
        return res
    end

    if res.state == "regressed" then
        local remote_txt = res.remote_pct and (tostring(math.floor(res.remote_pct * 100 + 0.5)) .. "%")
            or formatProgress(res.progress_type, res.last_value or 0)
        local cur_txt = formatProgress(res.progress_type, res.progress_value)
        UIManager:show(ConfirmBox:new({
            text = T(_("Skoob already has higher progress (%1). Sync %2 anyway?"), remote_txt, cur_txt),
            ok_text = _("Sync anyway"),
            cancel_text = _("Cancel"),
            ok_callback = function()
                local next_opts = shallowCopy(opts)
                next_opts.allow_regression = true
                next_opts.defer_notify = nil
                self:syncCurrentBook(next_opts)
            end,
        }))
        return res
    end

    if res.state == "sent" then
        local action_txt = res.updated and _("Progress updated on Skoob: %1.") or _("Progress sent to Skoob: %1.")
        local msg = T(action_txt, formatProgress(res.progress_type, res.progress_value))
        if res.moved_to_reading then
            msg = _("Moved to Reading.") .. " " .. msg
        end
        if flush_info and flush_info.sent > 0 then
            msg = msg .. "\n" .. T(_("Offline queue sent: %1 item(s)."), tostring(flush_info.sent))
        end
        return finishNotify(res, msg, 3)
    elseif res.state == "unchanged" then
        return finishNotify(res, T(_("Progress already synced (%1)."), formatProgress(res.progress_type, res.progress_value)), 2)
    elseif res.state == "queued" then
        return finishNotify(res, T(_("Saved to offline queue (%1). Will send when back online."), formatProgress(res.progress_type, res.progress_value)), 3)
    elseif res.state == "skipped_finished" then
        return finishNotify(res, _("Book already marked as Read on Skoob. Change status to Rereading to sync progress again."), 4)
    elseif res.state == "auth_failed" then
        return finishNotify(res, _("Authentication failed. Please sign in to Skoob again."), 4)
    else
        return finishNotify(res, T(_("Could not sync (HTTP %1)."), tostring(res.status or "?")), 4)
    end
end

function Skoob:flushOutboxQuietly()
    if not self.settings:isConnected() or not self:isOnline() then
        return
    end
    if #self.settings:outbox() == 0 then
        return
    end
    self.sync:flushOutbox()
end

function Skoob:showFlushOutbox()
    local pending = #self.settings:outbox()
    if pending == 0 then
        self:notify(_("Offline queue is empty."), 2)
        return
    end
    if not self:isOnline() then
        self:notify(T(_("Offline. %1 item(s) waiting in queue."), tostring(pending)), 3)
        return
    end

    local res = self.sync:flushOutbox()
    if res.auth_failed then
        self:notify(_("Auth failed while sending queue. Please sign in again."), 4)
        return
    end
    self:notify(T(_("Queue processed: %1 sent, %2 pending, %3 dropped."),
        tostring(res.sent), tostring(res.remaining), tostring(res.dropped)), 3)
end

function Skoob:showLoginDialog(draft)
    local saved_remember, saved_email, saved_password = self.settings:savedLogin()
    local remember = draft and draft.remember
    if remember == nil then
        remember = saved_remember
    end
    local init_email = (draft and draft.email) or saved_email or ""
    local init_password = (draft and draft.password) or saved_password or ""
    local remember_label = remember and _("Remember login: On") or _("Remember login: Off")

    local dialog
    dialog = MultiInputDialog:new({
        title = _("Sign in to Skoob"),
        fields = {
            {
                text = init_email,
                hint = _("E-mail"),
            },
            {
                text = init_password,
                hint = _("Password (old accounts)"),
                text_type = "password",
            },
        },
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("Sign in"),
                    is_enter_default = true,
                    callback = function()
                        local fields = dialog:getFields()
                        local email = trim(fields and fields[1])
                        local password = tostring(fields and fields[2] or "")
                        if email == "" or password == "" then
                            self:notify(_("Enter your e-mail and password."), 2)
                            return
                        end
                        UIManager:close(dialog)
                        self:performLogin(email, password, remember)
                    end,
                },
            },
            {
                {
                    text = _("Sign in with e-mail link"),
                    callback = function()
                        local fields = dialog:getFields()
                        local email = trim(fields and fields[1])
                        if email == "" then
                            self:notify(_("Enter your e-mail."), 2)
                            return
                        end
                        if remember then
                            self.settings:setSavedLogin(email, "")
                        else
                            self.settings:clearSavedLogin()
                        end
                        UIManager:close(dialog)
                        self:startEmailLinkLogin(email)
                    end,
                },
            },
            {
                {
                    text = remember_label,
                    callback = function()
                        local fields = dialog:getFields()
                        local cur_email = trim(fields and fields[1])
                        local cur_password = tostring(fields and fields[2] or "")
                        UIManager:close(dialog)
                        self:showLoginDialog({
                            email = cur_email,
                            password = cur_password,
                            remember = not remember,
                        })
                    end,
                },
            },
        },
    })
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Skoob:finishLogin(data, email_fallback)
    self.auth_notified = false
    self._quote_backfill_prompting = nil
    self.shelf_state.items = {}
    self.shelf_state.page = 1
    self.shelf_state.total_pages = 1
    self.shelf_state.search_term = nil
    self.shelf_state.loading_more = false
    self.shelf_state.offline = false
    self.shelf_state.error = nil
    self.search_state.items = {}
    self.search_state.query = ""
    self.search_state.offline = false
    self.search_state.error = nil
    if self.covers and type(self.covers.clearFailed) == "function" then
        self.covers:clearFailed()
    end

    local me = Dialogs.withLoading(_("Loading profile…"), function()
        return self.api:getMe()
    end)
    if type(me) == "table" then
        self.settings:setUser({
            id = me.id and tostring(me.id) or (data and data.id and tostring(data.id) or nil),
            name = me.name,
            username = me.username,
            photo_filename = me.photo_filename,
            bio = me.bio or me.about,
        })
    end

    Dialogs.withLoading(_("Loading profile…"), function()
        return self:refreshStats(true)
    end)
    if self:isReaderOpen() and self:currentLink() ~= nil then
        self:scheduleIntervalSync()
    end
    local user = self.settings:user()
    local label = (user and (user.name or user.username)) or email_fallback or _("Connected")
    self:notify(T(_("Connected to Skoob as %1."), label), 3)
    self:showPanel(false)
end

function Skoob:performLogin(email, password, remember)
    if not self:isOnline() then
        self:notify(_("Connect to the internet to sign in to Skoob."), 3)
        return
    end

    local data, status, err = Dialogs.withLoading(_("Signing in to Skoob…"), function()
        return self.api:signIn(email, password)
    end)
    if data == nil then
        self:notify(T(_("Sign-in failed (%1)."), tostring(err or status or _("error"))), 4)
        return
    end

    if remember then
        self.settings:setSavedLogin(email, password)
    elseif remember == false then
        self.settings:clearSavedLogin()
    end

    self:finishLogin(data, email)
end

function Skoob:startEmailLinkLogin(email)
    if not self:isOnline() then
        self:notify(_("Connect to the internet to sign in to Skoob."), 3)
        return
    end

    local data, status, err = Dialogs.withLoading(_("Sending login link…"), function()
        return self.api:requestLoginLink(email)
    end)
    if data == nil then
        if status == 404 then
            self:notify(_("E-mail not found on Skoob."), 4)
        else
            self:notify(T(_("Could not send login link (%1)."), tostring(err or status or _("error"))), 4)
        end
        return
    end

    self:showLinkReceiver(email)
end

function Skoob:showLinkReceiver(email)
    self:stopLinkLogin()
    local ok_qr, QRMessage = pcall(require, "ui/widget/qrmessage")
    if not ok_qr or QRMessage == nil then
        self:notify(_("Link sent! Paste the link from your e-mail below."), 4)
        self:showManualLinkDialog(email)
        return
    end

    local receiver = LinkLogin:new()
    local qr_widget = nil
    local handled = false

    local local_url, start_err = receiver:start(function(raw_link)
        handled = true
        self.link_login = nil
        if qr_widget ~= nil then
            UIManager:close(qr_widget)
        end
        UIManager:nextTick(function()
            self:performTokenLogin(raw_link, email)
        end)
    end, function()
        handled = true
        self.link_login = nil
        if qr_widget ~= nil then
            UIManager:close(qr_widget)
        end
        self:notify(_("Timed out waiting for link. Paste it manually if needed."), 4)
        UIManager:nextTick(function()
            self:showManualLinkDialog(email)
        end)
    end)

    if local_url == nil then
        logger.warn("Skoob: link receiver fallback:", tostring(start_err))
        self:notify(_("Link sent! Paste the link from your e-mail below."), 4)
        self:showManualLinkDialog(email)
        return
    end

    local sw, sh = Device.screen:getWidth(), Device.screen:getHeight()
    local qr_size = math.floor(math.min(sw, sh) * 0.78)
    self.link_login = receiver
    qr_widget = QRMessage:new({
        text = local_url,
        width = qr_size,
        height = qr_size,
    })
    self.link_login_widget = qr_widget
    local orig_close = qr_widget.onCloseWidget
    qr_widget.onCloseWidget = function(widget, ...)
        if orig_close then
            orig_close(widget, ...)
        end
        if self.link_login_widget == widget then
            self.link_login_widget = nil
        end
        if self.link_login == receiver then
            self:stopLinkLogin()
        end
        if not handled and not widget._skoob_handled then
            handled = true
            UIManager:nextTick(function()
                self:showManualLinkDialog(email)
            end)
        end
    end

    UIManager:show(qr_widget)
    local ok_notif, Notification = pcall(require, "ui/widget/notification")
    if ok_notif and Notification and type(Notification.notify) == "function" then
        pcall(function()
            Notification:notify(_("Link sent! Scan the QR code on your phone to paste it (or tap to paste manually)."))
        end)
    end
end

function Skoob:showManualLinkDialog(email)
    local dialog
    dialog = InputDialog:new({
        title = _("Paste Skoob login link"),
        input_hint = _("E-mail link or token"),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("Sign in"),
                    is_enter_default = true,
                    callback = function()
                        local raw_link = trim(dialog:getInputText())
                        if raw_link == "" then
                            self:notify(_("Paste the link or token from your e-mail."), 2)
                            return
                        end
                        UIManager:close(dialog)
                        self:performTokenLogin(raw_link, email)
                    end,
                },
            },
        },
    })
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Skoob:performTokenLogin(raw_link, email_fallback)
    if not self:isOnline() then
        self:notify(_("Connect to the internet to sign in to Skoob."), 3)
        return
    end

    local data, status, err = Dialogs.withLoading(_("Signing in to Skoob…"), function()
        local token, resolve_err = self.api:resolveEmailToken(raw_link)
        if not token then
            return nil, nil, resolve_err or "invalid_link"
        end
        return self.api:signInByToken(token)
    end)

    if data == nil then
        if err == "invalid_link" then
            self:notify(_("Invalid login link or token. Copy the full link from the Skoob e-mail."), 4)
        else
            self:notify(T(_("Sign-in failed (%1)."), tostring(err or status or _("error"))), 4)
        end
        return
    end

    self:finishLogin(data, email_fallback)
end

function Skoob:showSearchDialog()
    if not self.settings:isConnected() then
        self:openHub({ tab = "shelf" })
        return
    end

    local default_query = self.search_state.query or ""
    if default_query == "" and self.digest ~= nil then
        local props = self:docProps()
        default_query = props.isbn or props.title or ""
    end

    local dialog
    dialog = InputDialog:new({
        title = _("Search book on Skoob"),
        input = default_query,
        input_hint = _("Title or ISBN"),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("Search"),
                    is_enter_default = true,
                    callback = function()
                        local query = trim(dialog:getInputText())
                        if #query < SEARCH_MIN_LENGTH then
                            self:notify(_("Type at least 2 characters."), 2)
                            return
                        end
                        UIManager:close(dialog)
                        self:performBookSearch(query)
                    end,
                },
            },
        },
    })
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Skoob:performBookSearch(query)
    if not self.active_hub then
        self:openHub({ tab = "search" })
    elseif type(self.active_hub.switchTab) == "function" then
        self.active_hub:switchTab("search")
    else
        self.active_hub.page_stack = {}
        self.active_hub.return_to_reader = false
        self.active_hub.active_tab = "search"
    end

    if not self:isOnline() then
        self.search_state = {
            query = query,
            items = {},
            can_link = self.digest ~= nil,
            offline = true,
            error = nil,
        }
        self.active_hub:update({ active_tab = "search", search = self.search_state })
        return
    end

    local res, status, err = Dialogs.withLoading(_("Searching Skoob…"), function()
        return self.api:searchBooks(query, 1, 20)
    end)
    if res == nil then
        self:notify(T(_("Search failed (%1)."), tostring(err or status or _("error"))), 4)
        self.search_state = {
            query = query,
            items = {},
            can_link = self.digest ~= nil,
            offline = false,
            error = tostring(err or status or _("error")),
        }
        self.active_hub:update({ active_tab = "search", search = self.search_state })
        return
    end

    local items = type(res.items) == "table" and res.items or {}
    self.search_state = {
        query = query,
        items = items,
        can_link = self.digest ~= nil,
        offline = false,
        error = nil,
    }
    self.active_hub:update({ active_tab = "search", search = self.search_state })
    self.active_hub:enqueueMissingCovers(items)
end

function Skoob:applyBookMetadata(book, details, options, opts)
    opts = opts or {}
    local target_digest = opts.digest or self.digest
    local link = target_digest and self.settings:getLink(target_digest) or nil
    if link == nil and book and book.edition_id then
        target_digest, link = self:findLinkByEdition(book.edition_id)
    end
    local doc_path = opts.doc_path or (target_digest == self.digest and self:documentPath() or nil) or (link and link.doc_path)
    if target_digest == nil or doc_path == nil or doc_path == "" or link == nil then
        return { ok = false, reason = "unlinked" }
    end
    if not self:fileExists(doc_path) then
        return { ok = false, reason = "missing_file" }
    end

    local edition_id = tonumber((details and details.edition_id) or (book and book.edition_id) or link.edition_id)
    local target_book = book or {
        edition_id = edition_id,
        title = link.title,
        author = link.author,
        cover_filename = link.cover_filename,
        year = link.year,
    }
    local fetched_details = details
    local fetched_options = options
    local cover_src = edition_id and self.covers:cachedPath(edition_id) or nil

    local function fetchMissing()
        if self:isOnline() and edition_id then
            if fetched_details == nil then
                fetched_details = self.api:getBookDetails(edition_id)
            end
            if fetched_options == nil then
                fetched_options = self.api:getBookOptions(edition_id)
            end
            local cover_url = (fetched_details and fetched_details.cover_filename)
                or (fetched_options and fetched_options.cover_filename)
                or target_book.cover_filename
                or link.cover_filename
            if cover_src == nil and Covers.isAllowedUrl(cover_url) then
                cover_src = self.covers:download(edition_id, cover_url, true)
            end
        end
    end

    if opts.show_loading ~= false and self:isOnline() and (fetched_details == nil or cover_src == nil) then
        Dialogs.withLoading(_("Updating book metadata…"), fetchMissing)
    else
        fetchMissing()
    end

    local cover_url = (fetched_details and fetched_details.cover_filename)
        or (fetched_options and fetched_options.cover_filename)
        or target_book.cover_filename
        or link.cover_filename
    local res = Metadata.apply({
        doc_path = doc_path,
        digest = target_digest,
        book = target_book,
        details = fetched_details,
        options = fetched_options,
        cover_src = cover_src,
        cover_expected = Covers.isAllowedUrl(cover_url) or cover_src ~= nil,
        existing_backup = link.metadata_backup,
        ui = self.ui,
    })

    if res.ok then
        link.doc_path = doc_path
        link.metadata_applied = true
        link.metadata_cover_applied = res.cover_applied == true
        link.metadata_backup = res.backup
        link.metadata_edition_id = edition_id
        self.settings:setLink(target_digest, link)
    end

    if opts.after_fn then
        opts.after_fn(res)
    end

    if res.ok then
        if res.cover_pending then
            self:notify(_("Metadata updated from Skoob. Cover pending (connect and tap Update metadata)."), 4)
        else
            self:notify(_("Metadata and cover updated from Skoob."), 3)
        end
    elseif not opts.silent then
        self:notify(T(_("Could not update metadata (%1)."), tostring(res.reason or _("error"))), 4)
    end
    return res
end

function Skoob:restoreBookMetadata(after_fn, opts)
    opts = opts or {}
    local target_digest = opts.digest or self.digest
    local link = target_digest and self.settings:getLink(target_digest) or nil
    local doc_path = opts.doc_path or (target_digest == self.digest and self:documentPath() or nil) or (link and link.doc_path)
    if target_digest == nil or doc_path == nil or doc_path == "" or link == nil or not link.metadata_applied then
        return { ok = false, reason = "not_applied" }
    end

    local res = Metadata.restore({
        doc_path = doc_path,
        digest = target_digest,
        backup = link.metadata_backup,
        ui = self.ui,
    })

    if res.ok then
        link.metadata_applied = nil
        link.metadata_cover_applied = nil
        link.metadata_backup = nil
        link.metadata_edition_id = nil
        self.settings:setLink(target_digest, link)
    end

    if after_fn then
        after_fn(res)
    end

    if res.ok then
        if res.restored_previous then
            self:notify(_("Previous custom metadata restored."), 3)
        else
            self:notify(_("Original metadata restored."), 3)
        end
    else
        self:notify(T(_("Could not restore metadata (%1)."), tostring(res.reason or _("error"))), 4)
    end
    return res
end

function Skoob:promptMetadataOnLink(book, details, options, after_fn)
    UIManager:show(Dialogs.ActionsSheet:new({
        title = _("Apply Skoob metadata and cover?"),
        actions = {
            {
                id = "apply_once",
                label = _("Apply"),
                icon = "check",
                callback = function()
                    self:applyBookMetadata(book, details, options, { after_fn = after_fn })
                end,
            },
            {
                id = "apply_always",
                label = _("Always apply"),
                icon = "link",
                callback = function()
                    self.settings:setMetadataSyncMode("always")
                    if self.active_hub then
                        self.active_hub:update({ settings_rows = self:buildSettingsRows() })
                    end
                    self:applyBookMetadata(book, details, options, { after_fn = after_fn })
                end,
            },
            {
                id = "not_now",
                label = _("Not now"),
                icon = "close",
                callback = function()
                    if after_fn then after_fn({ ok = false, reason = "skipped" }) end
                end,
            },
        },
    }))
end

function Skoob:linkBook(book, link_opts)
    if self.digest == nil or book == nil or book.edition_id == nil then
        return false
    end
    link_opts = type(link_opts) == "table" and link_opts or {}

    local prev_link = self.settings:getLink(self.digest)
    local next_edition = tonumber(book.edition_id)
    if type(prev_link) == "table" and prev_link.edition_id ~= nil
        and tonumber(prev_link.edition_id) ~= next_edition
        and not link_opts.confirmed_replace then
        local prev_title = prev_link.title or tostring(prev_link.edition_id)
        local next_title = book.title or book.book_title or tostring(next_edition)
        UIManager:show(ConfirmBox:new({
            text = T(_("The open book is already linked to \"%1\". Replace link with \"%2\"?"), prev_title, next_title),
            ok_text = _("Replace link"),
            cancel_text = _("Cancel"),
            ok_callback = function()
                local next_opts = shallowCopy(link_opts)
                next_opts.confirmed_replace = true
                self:linkBook(book, next_opts)
            end,
        }))
        return false
    end

    local doc_path = self:documentPath()
    local doc_summary = Stats.readDocSummary(self.ui and self.ui.doc_settings)
    local cur_pct = self:currentPercent()
    local link = {
        edition_id = tonumber(book.edition_id),
        title = book.title or book.book_title,
        author = book.author,
        pages = tonumber(book.pages),
        status = book.status,
        rating = tonumber(book.rating),
        cover_filename = book.cover_filename,
        doc_path = doc_path or (type(prev_link) == "table" and prev_link.doc_path or nil),
        last_koreader_status = doc_summary.skoob_status,
        last_koreader_rating = doc_summary.rating,
        synced_at = nil,
    }
    local same_edition = type(prev_link) == "table" and tonumber(prev_link.edition_id) == tonumber(book.edition_id)
    if type(prev_link) == "table" then
        link.metadata_applied = prev_link.metadata_applied
        link.metadata_cover_applied = prev_link.metadata_cover_applied
        link.metadata_backup = prev_link.metadata_backup
        link.metadata_edition_id = prev_link.metadata_edition_id
        if same_edition then
            for _i, keep_key in ipairs({
                "quote_map",
                "quotes_backfill_asked",
                "last_progress_type",
                "last_progress_value",
                "remote_progress_pct",
                "history_entry",
                "reading_dates",
                "started_at",
                "finished_at",
                "started_at_synced",
                "reread_since",
                "synced_finished",
            }) do
                link[keep_key] = prev_link[keep_key]
            end
        end
    end
    self.settings:setLink(self.digest, link)
    self.opened_as_finished = Stats.isBookFinished(doc_summary, cur_pct)
    self.position = Stats.newPositionTracker(cur_pct, link.pages)

    local fetched_options = link_opts.options
    if self:isOnline() then
        local function fetchLinkInfo()
            local options = fetched_options or self.api:getBookOptions(link.edition_id)
            local hist = type(self.api.getBookHistory) == "function" and self.api:getBookHistory(link.edition_id, 1, 1) or nil
            local d_resp = type(self.api.getReadingDates) == "function" and self.api:getReadingDates(link.edition_id) or nil
            return options, hist, d_resp
        end
        local options, hist, d_resp = Dialogs.withLoading(_("Linking book…"), fetchLinkInfo)
        if type(options) == "table" then
            fetched_options = options
            if tonumber(options.pages) and tonumber(options.pages) > 0 then
                link.pages = tonumber(options.pages)
                self.position = Stats.newPositionTracker(cur_pct, link.pages)
            end
            if options.status ~= nil then
                link.status = options.status
            end
            if options.rating ~= nil then
                link.rating = tonumber(options.rating)
            end
            if options.cover_filename ~= nil then
                link.cover_filename = options.cover_filename
            end
        end
        if type(hist) == "table" and type(hist.items) == "table" and hist.items[1] ~= nil then
            local remote_pct = Sync.extractRemotePercent(hist.items[1], link.pages)
            if remote_pct ~= nil then
                link.remote_progress_pct = remote_pct
            end
        end
        local raw_items = (type(d_resp) == "table" and (d_resp.items or d_resp.dates or (d_resp[1] ~= nil and d_resp))) or nil
        if type(raw_items) == "table" then
            local normalized = {}
            for _i, item in ipairs(raw_items) do
                if type(item) == "table" then
                    normalized[#normalized + 1] = {
                        id = (item.id ~= nil and item.id ~= "") and tostring(item.id) or nil,
                        started_at = Stats.parseDate(item.started_at),
                        finished_at = Stats.parseDate(item.finished_at),
                    }
                end
            end
            link.reading_dates = normalized
            local latest = normalized[#normalized]
            if latest then
                link.started_at = latest.started_at
                link.finished_at = latest.finished_at
            end
        end
        self.settings:setLink(self.digest, link)
        if link.cover_filename then
            self:scheduleCoverDownload(link.edition_id, link.cover_filename)
        end
    end

    local skip_auto = link.status == "read"
        or link.status == "abandoned"
        or (self.opened_as_finished and link.status ~= "rereading")
    if not skip_auto then
        self:scheduleIntervalSync()
    else
        self.interval_task = self:cancelTask(self.interval_task)
    end

    self:notify(T(_("Linked to: %1"), link.title or tostring(link.edition_id)), 3)

    if link_opts.on_linked then
        link_opts.on_linked(link)
    end

    local should_prompt_finished = self.opened_as_finished
        and link.status ~= "read"
        and link.status ~= "rereading"
        and not link_opts.skip_finished_prompt

    local function afterMeta(meta_res)
        if link_opts.after_metadata then
            link_opts.after_metadata(meta_res)
        end
        if should_prompt_finished then
            self:promptFinishedBookSync(link)
        end
    end

    if not link_opts.skip_metadata_prompt then
        local meta_mode = self.settings:metadataSyncMode()
        if meta_mode == "always" then
            self:applyBookMetadata(book, link_opts.details, fetched_options, {
                auto = true,
                after_fn = afterMeta,
            })
            return true
        elseif meta_mode == "ask" then
            self:promptMetadataOnLink(book, link_opts.details, fetched_options, afterMeta)
            return true
        end
    end

    if should_prompt_finished then
        self:promptFinishedBookSync(link)
    end
    return true
end

function Skoob:showShelfSearchDialog(active_filter, return_fn)
    local dialog
    dialog = InputDialog:new({
        title = _("Search in bookshelf"),
        input = self.shelf_state.search_term or "",
        input_hint = _("Title, author or publisher"),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("Search"),
                    is_enter_default = true,
                    callback = function()
                        local term = trim(dialog:getInputText())
                        UIManager:close(dialog)
                        self:showBookshelf(active_filter, 1, term ~= "" and term or nil, return_fn)
                    end,
                },
            },
        },
    })
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Skoob:linkedProgressForEdition(edition_id)
    local links = self.settings:links()
    local target = tonumber(edition_id)
    for digest, link in pairs(links) do
        if tonumber(link.edition_id) == target then
            if digest == self.digest then
                local cur = self:currentPercent()
                if cur ~= nil then
                    return cur
                end
            end
            if link.last_progress_type == "pages" and link.pages and tonumber(link.pages) > 0 then
                return math.max(0, math.min(1, (tonumber(link.last_progress_value) or 0) / tonumber(link.pages)))
            elseif link.last_progress_type == "percentage" then
                return math.max(0, math.min(1, (tonumber(link.last_progress_value) or 0) / 100))
            end
        end
    end
    return nil
end

function Skoob:showBookshelf(filter, page, search_term, return_fn)
    if not self.settings:isConnected() then
        self:openHub({ tab = "shelf", on_close = return_fn })
        return
    end
    local shelf_filter = filter or self.shelf_state.filter or "reading"
    local shelf_page = page or 1
    if self.active_hub == nil then
        self:openHub({ tab = "shelf", on_close = return_fn, enqueue_covers = false })
    elseif type(self.active_hub.switchTab) == "function" then
        self.active_hub:switchTab("shelf")
    else
        self.active_hub.page_stack = {}
        self.active_hub.return_to_reader = false
        self.active_hub.active_tab = "shelf"
    end
    self:loadBookshelfPage(shelf_filter, shelf_page, search_term, false)
end

function Skoob:showBookDetail(book, opts)
    if book == nil or book.edition_id == nil then
        return
    end
    local direct_from_reader = type(opts) == "table" and opts.direct_from_reader == true
    local edition_id = tonumber(book.edition_id)
    local cur_link = self:currentLink()
    local is_linked = cur_link ~= nil and tonumber(cur_link.edition_id) == edition_id
    local matched_digest, matched_link = self:findLinkByEdition(edition_id)
    local open_doc_path = is_linked and self:documentPath() or nil
    if is_linked and open_doc_path and cur_link and cur_link.doc_path ~= open_doc_path then
        cur_link.doc_path = open_doc_path
        self.settings:setLink(self.digest, cur_link)
        matched_link = cur_link
    end
    local meta_digest = is_linked and self.digest or matched_digest
    local meta_doc_path = open_doc_path or (matched_link and matched_link.doc_path) or nil
    local can_manage_metadata = meta_digest ~= nil and type(meta_doc_path) == "string" and meta_doc_path ~= ""
    local can_open_book = (not is_linked) and matched_link ~= nil
        and type(matched_link.doc_path) == "string" and matched_link.doc_path ~= ""

    local details = nil
    local options = nil
    local history_items = nil
    local reading_dates = nil
    if self:isOnline() then
        details, options, history_items, reading_dates = Dialogs.withLoading(_("Loading book details…"), function()
            local d = self.api:getBookDetails(edition_id)
            local o = self.api:getBookOptions(edition_id)
            local h = self.api:getBookHistory(edition_id, 1, 5)
            local rd = type(self.api.getReadingDates) == "function" and self.api:getReadingDates(edition_id) or nil
            local cover_url = (d and d.cover_filename) or book.cover_filename
            if Covers.isAllowedUrl(cover_url) and self.covers:cachedPath(edition_id) == nil then
                self.covers:download(edition_id, cover_url)
            end
            local parsed_dates = {}
            local raw_items = (type(rd) == "table" and (rd.items or rd.dates or (rd[1] ~= nil and rd))) or nil
            if type(raw_items) == "table" then
                for _i, entry in ipairs(raw_items) do
                    if type(entry) == "table" then
                        parsed_dates[#parsed_dates + 1] = {
                            id = (entry.id ~= nil and entry.id ~= "") and tostring(entry.id) or nil,
                            started_at = Stats.parseDate(entry.started_at),
                            finished_at = Stats.parseDate(entry.finished_at),
                        }
                    end
                end
            elseif matched_link and type(matched_link.reading_dates) == "table" then
                parsed_dates = matched_link.reading_dates
            end
            return d, o, (type(h) == "table" and h.items or {}), parsed_dates
        end)
    elseif matched_link and type(matched_link.reading_dates) == "table" then
        reading_dates = matched_link.reading_dates
    end

    local cover_path = self.covers:cachedPath(edition_id)
    local cover_image = (cover_path == nil and is_linked) and self.covers:localCoverImage(self.ui) or nil

    local progress_pct = nil
    local progress_text = nil
    if is_linked then
        local cur_pct = self:currentPercent()
        if cur_pct ~= nil then
            progress_pct = cur_pct
            progress_text = self:progressSummary(cur_link, cur_pct)
        end
    elseif type(history_items) == "table" and history_items[1] and type(history_items[1].history) == "table" then
        local h = history_items[1].history
        if tonumber(h.progress) ~= nil then
            progress_pct = math.max(0, math.min(1, tonumber(h.progress) / 100))
            progress_text = h.pages_count or (tostring(h.progress) .. "%")
        end
    end

    local local_highlights_count = 0
    if meta_digest ~= nil then
        local hl_list = Quotes.extractLocalHighlights({
            ui = is_linked and self.ui or nil,
            doc_settings = is_linked and (self.ui and self.ui.doc_settings) or nil,
            doc_path = (not is_linked) and meta_doc_path or nil,
            default_color = self.settings:defaultQuoteColor(),
        })
        local_highlights_count = #hl_list
    end

    local merged_status = (options and options.status) or book.status or (is_linked and cur_link.status)
    local merged_rating = (options and options.rating) or (is_linked and cur_link.rating) or book.rating
    local detail_data = {
        book = book,
        details = details,
        options = options,
        status = merged_status,
        rating = merged_rating,
        history = history_items,
        reading_dates = reading_dates,
        local_highlights_count = local_highlights_count,
        cover_path = cover_path,
        cover_image = cover_image,
        progress_pct = progress_pct,
        progress_text = progress_text,
        is_linked = is_linked,
        can_link = self.digest ~= nil and not is_linked,
        has_other_link = (not is_linked) and cur_link ~= nil and cur_link.edition_id ~= nil,
        can_open_book = can_open_book,
        can_manage_metadata = can_manage_metadata,
        metadata_applied = can_manage_metadata and matched_link ~= nil and matched_link.metadata_applied == true,
        zlibrary_enabled = self.settings:isEnabled("zlibrary_enabled", false),
        expanded = false,
        revealed_spoilers = {},
    }

    local function makeDetailCallbacks()
        local function refreshTarget()
            if self.active_hub then
                self.active_hub:refresh()
            end
        end
        return {
            on_detail_status = function(target_book)
                self:showStatusDialog({
                    edition_id = edition_id,
                    title = (details and details.title) or target_book.title,
                    status = detail_data.status,
                    is_linked = detail_data.is_linked,
                }, function(result)
                    if result and result.ok and result.status then
                        detail_data.status = result.status
                        book.status = result.status
                        for _i, item in ipairs(self.shelf_state.items or {}) do
                            if tonumber(item.edition_id) == edition_id then
                                item.status = result.status
                            end
                        end
                    end
                    refreshTarget()
                end)
            end,
            on_detail_rate = function(target_book)
                self:showRatingDialog(nil, {
                    edition_id = edition_id,
                    title = (details and details.title) or target_book.title,
                    rating = detail_data.rating,
                    is_linked = detail_data.is_linked,
                }, function(result)
                    if result and result.ok and result.rating ~= nil then
                        detail_data.rating = result.rating
                        book.rating = result.rating
                        for _i, item in ipairs(self.shelf_state.items or {}) do
                            if tonumber(item.edition_id) == edition_id then
                                item.rating = result.rating
                            end
                        end
                    end
                    refreshTarget()
                end)
            end,
            on_detail_comment = function()
                local origin_hub = self.active_hub
                local reload_opts = type(opts) == "table" and shallowCopy(opts) or nil
                if reload_opts then
                    reload_opts.trigger_metadata_sync = nil
                end
                self:showCommentUpdateDialog(function()
                    if self.active_hub == origin_hub then
                        self:showBookDetail(book, reload_opts)
                    end
                end)
            end,
            on_detail_dates = function(target_book)
                self:showReadingDatesDialog({
                    edition_id = edition_id,
                    title = (details and details.title) or (target_book and target_book.title) or book.title,
                    is_linked = detail_data.is_linked,
                    digest = meta_digest,
                    reading_dates = detail_data.reading_dates,
                }, function(result)
                    if result and result.ok and type(result.entries) == "table" then
                        detail_data.reading_dates = result.entries
                    end
                    if self.active_hub then
                        local ob = self.settings:outbox()
                        self.active_hub:update({ outbox = ob, pending_count = #ob })
                    end
                    refreshTarget()
                end)
            end,
            on_detail_quotes = function(target_book)
                self:showQuotesPage({
                    edition_id = edition_id,
                    title = (details and details.title) or (target_book and target_book.title) or book.title,
                    is_linked = detail_data.is_linked,
                    digest = meta_digest,
                    doc_path = meta_doc_path,
                })
            end,
            on_detail_download = function(target_book)
                self:downloadBookViaZlibrary(target_book or book, details)
            end,
            on_detail_sync = function()
                local res = self:syncCurrentBook({ force = true })
                if res and res.moved_to_reading then
                    detail_data.status = "reading"
                    book.status = "reading"
                    for _i, item in ipairs(self.shelf_state.items or {}) do
                        if tonumber(item.edition_id) == edition_id then
                            item.status = "reading"
                        end
                    end
                end
                if self.active_hub then
                    local ob = self.settings:outbox()
                    self.active_hub:update({ outbox = ob, pending_count = #ob })
                end
            end,
            on_detail_open_book = function()
                self:openLinkedBook(edition_id)
            end,
            on_detail_link = function(chosen)
                self:linkBook(chosen, {
                    details = details,
                    options = options,
                    on_linked = function(linked)
                        meta_digest = self.digest
                        meta_doc_path = self:documentPath() or (linked and linked.doc_path) or nil
                        detail_data.is_linked = true
                        detail_data.can_link = false
                        detail_data.has_other_link = false
                        detail_data.can_open_book = false
                        detail_data.can_manage_metadata = meta_digest ~= nil and type(meta_doc_path) == "string" and meta_doc_path ~= ""
                        detail_data.metadata_applied = linked ~= nil and linked.metadata_applied == true
                        if linked then
                            detail_data.status = linked.status or detail_data.status
                            detail_data.rating = linked.rating or detail_data.rating
                            local cur_pct = self:currentPercent()
                            if cur_pct ~= nil then
                                detail_data.progress_pct = cur_pct
                                detail_data.progress_text = self:progressSummary(linked, cur_pct)
                            end
                        end
                        if meta_digest ~= nil then
                            local hl_list = Quotes.extractLocalHighlights({
                                ui = self.ui,
                                doc_settings = self.ui and self.ui.doc_settings or nil,
                                default_color = self.settings:defaultQuoteColor(),
                            })
                            detail_data.local_highlights_count = #hl_list
                        end
                        if self.active_hub then
                            local ob = self.settings:outbox()
                            self.active_hub:update({ outbox = ob, pending_count = #ob })
                        end
                    end,
                    after_metadata = function(meta_res)
                        if meta_res and meta_res.ok then
                            detail_data.metadata_applied = true
                        end
                        refreshTarget()
                    end,
                })
            end,
            on_detail_apply_metadata = function(chosen)
                self:applyBookMetadata(chosen or book, details, options, {
                    digest = meta_digest,
                    doc_path = meta_doc_path,
                    after_fn = function(meta_res)
                        if meta_res and meta_res.ok then
                            detail_data.metadata_applied = true
                        end
                        refreshTarget()
                    end,
                })
            end,
            on_detail_restore_metadata = function()
                self:restoreBookMetadata(function(res)
                    if res and res.ok then
                        detail_data.metadata_applied = false
                    end
                    refreshTarget()
                end, {
                    digest = meta_digest,
                    doc_path = meta_doc_path,
                })
            end,
        }
    end

    local detail_callbacks = makeDetailCallbacks()

    local same_open_detail = self.active_hub and self.active_hub:currentPage()
        and self.active_hub:currentPage().name == "book_detail"
        and self.active_hub:currentPage().data
        and self.active_hub:currentPage().data.book
        and tonumber(self.active_hub:currentPage().data.book.edition_id) == edition_id

    local target_hub = nil
    if same_open_detail then
        local top = self.active_hub:currentPage()
        top.data = detail_data
        top.callbacks = detail_callbacks
        self.active_hub:applyTopPageCallbacks()
        self.active_hub:refresh()
        target_hub = self.active_hub
    elseif self.active_hub and not direct_from_reader then
        self.active_hub:pushPage("book_detail", detail_data, detail_callbacks)
        target_hub = self.active_hub
    else
        local hub = self:openHub({
            return_to_reader = direct_from_reader,
            page_stack = { { name = "book_detail", data = detail_data, callbacks = detail_callbacks } },
            enqueue_covers = false,
        })
        target_hub = hub
    end

    if type(opts) == "table" and opts.trigger_metadata_sync and can_manage_metadata then
        local meta_mode = self.settings:metadataSyncMode()
        local function afterMeta(meta_res)
            if meta_res and meta_res.ok then
                detail_data.metadata_applied = true
            end
            if target_hub and self.active_hub == target_hub then
                target_hub:refresh()
            end
        end
        if meta_mode == "always" then
            self:applyBookMetadata(book, details, options, {
                auto = true,
                digest = meta_digest,
                doc_path = meta_doc_path,
                after_fn = afterMeta,
            })
        elseif meta_mode == "ask" then
            self:promptMetadataOnLink(book, details, options, afterMeta)
        end
    end
end

function Skoob:downloadBookViaZlibrary(book, details)
    if not self.settings:isEnabled("zlibrary_enabled", false) then
        if not SkoobZlib.isInstalled(self.ui) then
            self:notify(_("Z-Library plugin not detected. Install and enable zlibrary.koplugin first."), 4)
            return { ok = false, reason = "not_installed" }
        end
        UIManager:show(ConfirmBox:new({
            text = _("Z-Library integration is disabled. Enable it now?"),
            ok_text = _("Enable"),
            cancel_text = _("Cancel"),
            ok_callback = function()
                self.settings:set("zlibrary_enabled", true)
                if self.active_hub then
                    local top = self.active_hub:currentPage()
                    if top and top.name == "book_detail" and type(top.data) == "table" then
                        top.data.zlibrary_enabled = true
                    end
                    self.active_hub:update({
                        settings_rows = self:buildSettingsRows(),
                    })
                end
                self:notify(_("Z-Library integration enabled."), 2)
            end,
        }))
        return { ok = false, reason = "disabled" }
    end

    local res = SkoobZlib.searchAndAct(self.ui, book, details, {
        mode = self.settings:zlibraryMode(),
        offline = not self:isOnline(),
        notify = function(reason)
            if reason == "auth_required" then
                self:notify(_("Sign in to Z-Library to search and download books."), 3)
            end
        end,
        with_loading = function(fn)
            return Dialogs.withLoading(_("Searching Z-Library…"), fn)
        end,
    })

    if res.ok or res.reason == "auth_required" then
        return res
    end

    if res.reason == "not_installed" then
        self:notify(_("Z-Library plugin not detected. Install and enable zlibrary.koplugin first."), 4)
    elseif res.reason == "offline" then
        self:notify(_("Connect to the internet to search on Z-Library."), 3)
    elseif res.reason == "empty_query" then
        self:notify(_("Book has no title or ISBN to search on Z-Library."), 3)
    elseif res.reason == "no_results" then
        local fallback = res.fallback_query or ""
        UIManager:show(ConfirmBox:new({
            text = _("No results found on Z-Library. Open manual search?"),
            ok_text = _("Search"),
            cancel_text = _("Cancel"),
            ok_callback = function()
                if not SkoobZlib.openManualSearch(self.ui, fallback) then
                    self:notify(_("Could not open Z-Library search."), 3)
                end
            end,
        }))
    else
        self:notify(T(_("Z-Library search failed (%1)."), tostring(res.error or _("error"))), 4)
    end
    return res
end

function Skoob:promptFinishedBookSync(link, after_fn)
    if link == nil or self.digest == nil then
        if after_fn then after_fn({ ok = false, reason = "unlinked" }) end
        return
    end
    local doc_summary = Stats.readDocSummary(self.ui and self.ui.doc_settings)
    local local_dates = self:localReadingDates(self.digest, {
        is_finished = true,
        doc_summary = doc_summary,
        finished_before_session = true,
    })
    local range_txt = Stats.formatRange(local_dates.started_at, local_dates.finished_at)
    local title = range_txt
        and T(_("Finished book (%1)"), range_txt)
        or _("Book finished in KOReader")

    local use_koreader_rating = self.settings:isEnabled("sync_koreader_status", true) and doc_summary.rating or nil

    UIManager:show(Dialogs.ActionsSheet:new({
        title = title,
        actions = {
            {
                id = "sync_read",
                label = _("Sync as Read"),
                icon = "check",
                callback = function()
                    local sync_dates = self.settings:isEnabled("sync_reading_dates", true)
                    local res = self.sync:syncFinishedBook(self.digest, {
                        started_at = local_dates.started_at,
                        finished_at = local_dates.finished_at,
                        mode = (link.status == "rereading") and "reread" or "sync",
                        sync_dates = sync_dates,
                        rating = use_koreader_rating,
                        offline = not self:isOnline(),
                    })
                    if res.state == "sent" or res.state == "queued" or res.state == "unchanged" then
                        self.opened_as_finished = true
                        self.interval_task = self:cancelTask(self.interval_task)
                    end
                    if self.active_hub then
                        local top = self.active_hub:currentPage()
                        if top and top.name == "book_detail" and type(top.data) == "table" and top.data.book
                            and tonumber(top.data.book.edition_id) == tonumber(link.edition_id) then
                            top.data.status = "read"
                            if res.dates_res and type(res.dates_res.entries) == "table" then
                                top.data.reading_dates = res.dates_res.entries
                            end
                        end
                        local ob = self.settings:outbox()
                        self.active_hub:update({ outbox = ob, pending_count = #ob })
                    end
                    if res.state == "sent" or res.state == "unchanged" then
                        local msg = range_txt
                            and T(_("Marked as Read (%1)."), range_txt)
                            or _("Marked as Read on Skoob.")
                        self:notify(msg, 3)
                    elseif res.state == "queued" then
                        self:notify(_("Finished book saved offline."), 3)
                    elseif res.state == "auth_failed" then
                        self:notify(_("Authentication failed. Please sign in to Skoob again."), 4)
                    else
                        self:notify(_("Could not sync finished book."), 4)
                    end
                    if after_fn then after_fn(res) end
                end,
            },
            {
                id = "edit_dates",
                label = _("Edit dates & sync"),
                icon = "clock",
                callback = function()
                    self:showReadingDatesDialog({
                        edition_id = link.edition_id,
                        title = link.title,
                        is_linked = true,
                        digest = self.digest,
                        sync_as_read = true,
                        prefill_dates = local_dates,
                    }, after_fn)
                end,
            },
            {
                id = "not_now",
                label = _("Not now"),
                icon = "close",
                callback = function()
                    if after_fn then after_fn({ state = "skipped" }) end
                end,
            },
        },
    }))
end

function Skoob:showReadingDatesDialog(target, after_fn)
    target = type(target) == "table" and target or {}
    local link = self:currentLink()
    local is_linked = target.is_linked == true or (target.is_linked == nil and link ~= nil and (target.edition_id == nil or tonumber(target.edition_id) == tonumber(link.edition_id)))
    local target_digest = target.digest or (is_linked and self.digest or nil)
    if target_digest == nil and target.edition_id ~= nil then
        local found_dg, found_link = self:findLinkByEdition(target.edition_id)
        if found_dg ~= nil then
            target_digest = found_dg
            link = found_link
            is_linked = true
        end
    end
    local edition_id = target.edition_id or (link and link.edition_id)
    local title = target.title or (link and link.title) or ""

    if not self.settings:isConnected() or edition_id == nil then
        self:notify(_("Link this book to a Skoob edition first."), 3)
        if after_fn then after_fn() end
        return
    end

    local entries = target.reading_dates
    if entries == nil then
        if self:isOnline() and type(self.api.getReadingDates) == "function" then
            local rd = Dialogs.withLoading(_("Loading reading dates…"), function()
                return self.api:getReadingDates(edition_id)
            end)
            local raw_items = (type(rd) == "table" and (rd.items or rd.dates or (rd[1] ~= nil and rd))) or nil
            if type(raw_items) == "table" then
                entries = {}
                for _i, item in ipairs(raw_items) do
                    if type(item) == "table" then
                        entries[#entries + 1] = {
                            id = (item.id ~= nil and item.id ~= "") and tostring(item.id) or nil,
                            started_at = Stats.parseDate(item.started_at),
                            finished_at = Stats.parseDate(item.finished_at),
                        }
                    end
                end
            elseif link and type(link.reading_dates) == "table" then
                entries = link.reading_dates
            end
        elseif link and type(link.reading_dates) == "table" then
            entries = link.reading_dates
        end
    end
    entries = type(entries) == "table" and entries or {}

    local function openEditor(edit_opts)
        edit_opts = type(edit_opts) == "table" and edit_opts or {}
        local edit_mode = edit_opts.mode or "sync"
        local edit_index = edit_opts.index
        local prefill = edit_opts.prefill or {}
        local init_start = Stats.formatDisplay(prefill.started_at) or ""
        local init_finish = Stats.formatDisplay(prefill.finished_at) or ""

        local dialog
        local buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                        if after_fn then after_fn() end
                    end,
                },
                {
                    text = _("Save"),
                    is_enter_default = true,
                    callback = function()
                        local fields = dialog:getFields()
                        local raw_s = trim(fields and fields[1])
                        local raw_f = trim(fields and fields[2])
                        local today = self.sync:today()
                        local parsed_s = nil
                        local parsed_f = nil
                        if raw_s ~= "" then
                            parsed_s = Stats.parseDate(raw_s, { max_date = today })
                            if parsed_s == nil then
                                self:notify(_("Invalid date. Use DD/MM/YYYY."), 3)
                                return
                            end
                        end
                        if raw_f ~= "" then
                            parsed_f = Stats.parseDate(raw_f, { max_date = today })
                            if parsed_f == nil then
                                self:notify(_("Invalid date. Use DD/MM/YYYY."), 3)
                                return
                            end
                        end
                        if parsed_s == nil and parsed_f == nil then
                            self:notify(_("Enter at least one date."), 3)
                            return
                        end
                        if parsed_s and parsed_f and parsed_f < parsed_s then
                            self:notify(_("Finish date cannot be before start date."), 3)
                            return
                        end

                        UIManager:close(dialog)
                        local saved_res = nil
                        local notify_text = nil
                        local offline = not self:isOnline()

                        if target.sync_as_read and target_digest ~= nil then
                            local doc_summary = Stats.readDocSummary(self.ui and self.ui.doc_settings)
                            local r_res = self.sync:syncFinishedBook(target_digest, {
                                started_at = parsed_s,
                                finished_at = parsed_f,
                                mode = (link and link.status == "rereading") and "reread" or "sync",
                                sync_dates = true,
                                rating = self.settings:isEnabled("sync_koreader_status", true) and doc_summary.rating or nil,
                                offline = offline,
                                force_status = true,
                            })
                            if r_res.state == "sent" or r_res.state == "unchanged" then
                                if target_digest == self.digest then
                                    self.opened_as_finished = true
                                    self.interval_task = self:cancelTask(self.interval_task)
                                end
                                saved_res = { ok = true, entries = r_res.dates_res and r_res.dates_res.entries or nil, state = r_res.state }
                                notify_text = _("Reading dates saved.")
                            elseif r_res.state == "queued" then
                                if target_digest == self.digest then
                                    self.opened_as_finished = true
                                    self.interval_task = self:cancelTask(self.interval_task)
                                end
                                saved_res = { ok = true, state = "queued" }
                                notify_text = _("Reading dates saved offline.")
                            else
                                notify_text = _("Could not save reading dates.")
                            end
                            if saved_res and self.active_hub then
                                local top = self.active_hub:currentPage()
                                if top and top.name == "book_detail" and type(top.data) == "table" and top.data.book
                                    and tonumber(top.data.book.edition_id) == tonumber(edition_id) then
                                    top.data.status = "read"
                                    if type(saved_res.entries) == "table" then
                                        top.data.reading_dates = saved_res.entries
                                    end
                                end
                                local ob = self.settings:outbox()
                                self.active_hub:update({ outbox = ob, pending_count = #ob })
                            end
                        elseif is_linked and target_digest ~= nil then
                            local d_res = self.sync:syncReadingDates(target_digest, {
                                started_at = parsed_s,
                                finished_at = parsed_f,
                            }, {
                                mode = edit_mode,
                                index = edit_index,
                                overwrite_existing = true,
                                offline = offline,
                            })
                            if d_res.state == "sent" or d_res.state == "unchanged" then
                                saved_res = { ok = true, entries = d_res.entries, state = d_res.state }
                                notify_text = _("Reading dates saved.")
                            elseif d_res.state == "queued" then
                                saved_res = { ok = true, state = "queued" }
                                notify_text = _("Reading dates saved offline.")
                            else
                                notify_text = _("Could not save reading dates.")
                            end
                        else
                            if offline then
                                notify_text = _("Offline. Cannot update reading dates.")
                            else
                                local rd = self.api:getReadingDates(edition_id)
                                local remote_items = (type(rd) == "table" and (rd.items or rd.dates)) or {}
                                local merged = Sync.mergeReadingDates(remote_items, {
                                    started_at = parsed_s,
                                    finished_at = parsed_f,
                                }, {
                                    mode = edit_mode,
                                    index = edit_index,
                                    today = today,
                                    overwrite_existing = true,
                                })
                                if merged.err ~= nil then
                                    notify_text = _("Could not save reading dates.")
                                elseif not merged.changed then
                                    saved_res = { ok = true, entries = merged.entries, state = "unchanged" }
                                    notify_text = _("Reading dates saved.")
                                else
                                    local put_data = self.api:setReadingDates(edition_id, merged.payload)
                                    if put_data ~= nil then
                                        saved_res = { ok = true, entries = merged.entries, state = "sent" }
                                        notify_text = _("Reading dates saved.")
                                    else
                                        notify_text = _("Could not save reading dates.")
                                    end
                                end
                            end
                        end

                        if after_fn then after_fn(saved_res) end
                        if notify_text then self:notify(notify_text, 3) end
                    end,
                },
            },
        }

        if target_digest ~= nil then
            local local_dates = self:localReadingDates(target_digest, {
                is_finished = target.sync_as_read == true or (link and link.status == "read") or (target_digest == self.digest and self.opened_as_finished == true),
                finished_before_session = true,
            })
            if local_dates.started_at ~= nil or local_dates.finished_at ~= nil then
                buttons[#buttons + 1] = {
                    {
                        text = _("Use KOReader dates"),
                        callback = function()
                            UIManager:close(dialog)
                            openEditor({
                                mode = edit_mode,
                                index = edit_index,
                                prefill = local_dates,
                            })
                        end,
                    },
                }
            end
        end

        dialog = MultiInputDialog:new({
            title = title ~= "" and T(_("Reading dates — %1"), title) or _("Reading dates"),
            fields = {
                {
                    text = init_start,
                    hint = _("Start date (DD/MM/YYYY)"),
                },
                {
                    text = init_finish,
                    hint = _("Finish date (DD/MM/YYYY)"),
                },
            },
            buttons = buttons,
        })
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end

    if #entries > 1 and not target.sync_as_read and target.edit_index == nil then
        local actions = {}
        for idx, entry in ipairs(entries) do
            local label = Stats.formatRange(entry.started_at, entry.finished_at) or _("No dates")
            actions[#actions + 1] = {
                id = "date:" .. tostring(idx),
                label = tostring(idx) .. ": " .. label,
                icon = "clock",
                callback = function()
                    openEditor({ mode = "replace_index", index = idx, prefill = entry })
                end,
            }
        end
        actions[#actions + 1] = {
            id = "add_reading",
            label = _("+ Add reading"),
            icon = "clock",
            callback = function()
                local prefill = target.prefill_dates or {}
                openEditor({ mode = "append", prefill = prefill })
            end,
        }
        UIManager:show(Dialogs.ActionsSheet:new({
            title = _("Reading dates"),
            actions = actions,
        }))
        return
    end

    local default_prefill = target.prefill_dates
    local default_mode = "sync"
    local default_index = target.edit_index
    if default_index ~= nil and entries[default_index] ~= nil then
        default_mode = "replace_index"
        default_prefill = default_prefill or entries[default_index]
    elseif default_prefill == nil then
        default_prefill = entries[#entries] or (link and { started_at = link.started_at, finished_at = link.finished_at }) or {}
    end
    openEditor({ mode = default_mode, index = default_index, prefill = default_prefill })
end

function Skoob:sendHighlightAsQuote(digest, edition_id, item, opts)
    opts = opts or {}
    local include_loc = self.settings:isEnabled("quote_include_location", false)
    local color = Quotes.mapColor(item.raw_color or item.color, self.settings:defaultQuoteColor())
    local description = Quotes.buildDescription(item.note, item, include_loc)
    return self.sync:createQuote(digest, edition_id, {
        key = item.key,
        title = item.text,
        description = description,
        color = color,
    }, {
        book_title = opts.book_title,
        offline = opts.offline == true,
        api_options = opts.api_options,
    })
end

function Skoob:autoSyncQuotesIfEnabled(digest, opts)
    opts = opts or {}
    if not self.settings:isConnected() or not self.settings:isEnabled("auto_sync_quotes", false) then
        return { state = "disabled" }
    end
    local link = digest and self.settings:getLink(digest) or nil
    if link == nil or link.edition_id == nil then
        return { state = "unlinked" }
    end
    local highlights = Quotes.extractLocalHighlights({
        ui = (digest == self.digest) and self.ui or nil,
        doc_settings = (digest == self.digest and self.ui and self.ui.doc_settings) or nil,
        doc_path = (digest ~= self.digest) and link.doc_path or nil,
        default_color = self.settings:defaultQuoteColor(),
    })
    if #highlights == 0 then
        return { state = "empty" }
    end

    local qmap = type(link.quote_map) == "table" and link.quote_map or {}
    local pending = {}
    for _i, h in ipairs(highlights) do
        if qmap[h.key] == nil then
            pending[#pending + 1] = h
        end
    end
    if #pending == 0 then
        return { state = "unchanged", sent = 0 }
    end

    local online = opts.online
    if online == nil then
        online = self:isOnline()
    end

    if link.quotes_backfill_asked ~= true then
        if opts.silent then
            return { state = "awaiting_confirmation", count = #pending }
        end
        if self._quote_backfill_prompting then
            return { state = "prompting" }
        end
        self._quote_backfill_prompting = true
        UIManager:show(ConfirmBox:new({
            text = T(_("Send %1 existing highlight(s) to Skoob as quotes now?"), tostring(#pending)),
            ok_text = _("Send all"),
            cancel_text = _("Only new ones"),
            dismissable = false,
            ok_callback = function()
                self._quote_backfill_prompting = nil
                local cur = self.settings:getLink(digest)
                if cur == nil or not self.settings:isConnected() then
                    return
                end
                cur.quotes_backfill_asked = true
                self.settings:setLink(digest, cur)
                local sent_n, queued_n, fail_n, auth_err = 0, 0, 0, false
                Dialogs.withLoading(_("Sending quotes…"), function()
                    for _i, h in ipairs(pending) do
                        local res = self:sendHighlightAsQuote(digest, cur.edition_id, h, {
                            book_title = cur.title,
                            offline = not self:isOnline(),
                        })
                        if res.state == "sent" then
                            sent_n = sent_n + 1
                        elseif res.state == "queued" then
                            queued_n = queued_n + 1
                        elseif res.state == "auth_failed" then
                            auth_err = true
                            break
                        else
                            fail_n = fail_n + 1
                        end
                    end
                end)
                if auth_err then
                    self:notify(_("Authentication failed. Please sign in to Skoob again."), 4)
                elseif sent_n > 0 then
                    self:notify(T(_("%1 quote(s) sent to Skoob."), tostring(sent_n)), 3)
                elseif queued_n > 0 then
                    self:notify(T(_("%1 quote(s) saved to offline queue."), tostring(queued_n)), 3)
                elseif fail_n > 0 then
                    self:notify(_("Could not send quotes to Skoob."), 4)
                end
            end,
            cancel_callback = function()
                self._quote_backfill_prompting = nil
                local cur = self.settings:getLink(digest)
                if cur == nil or not self.settings:isConnected() then
                    return
                end
                cur.quotes_backfill_asked = true
                cur.quote_map = type(cur.quote_map) == "table" and cur.quote_map or {}
                local ts = os.time()
                for _i, h in ipairs(pending) do
                    if cur.quote_map[h.key] == nil then
                        cur.quote_map[h.key] = { skipped = true, synced_at = ts }
                    end
                end
                self.settings:setLink(digest, cur)
                self:notify(_("Only new highlights will be sent automatically."), 3)
            end,
        }))
        return { state = "prompted", count = #pending }
    end

    local sent_n, queued_n = 0, 0
    for _i, h in ipairs(pending) do
        local res = self:sendHighlightAsQuote(digest, link.edition_id, h, {
            book_title = link.title,
            offline = not online,
        })
        if res.state == "sent" then
            sent_n = sent_n + 1
        elseif res.state == "queued" then
            queued_n = queued_n + 1
        end
    end
    return { state = online and "sent" or "queued", sent = sent_n, queued = queued_n }
end

function Skoob:showQuoteEditorDialog(target, after_fn)
    if not self.settings:isConnected() then
        self:notify(_("Connect your Skoob account first."), 3)
        if after_fn then after_fn({ ok = false }) end
        return
    end
    target = type(target) == "table" and target or {}
    local edition_id = tonumber(target.edition_id)
    if not edition_id then
        self:notify(_("Link this book to a Skoob edition first."), 3)
        if after_fn then after_fn({ ok = false }) end
        return
    end
    local is_edit = target.feed_id ~= nil and tostring(target.feed_id) ~= ""
    local digest = target.digest
    local book_title = target.book_title or ""
    local selected_color = Quotes.normalizeColor(target.color, self.settings:defaultQuoteColor())
    local current_title = tostring(target.title or "")
    local current_desc = tostring(target.description or "")

    local function nextColor(hex)
        for i, c in ipairs(Quotes.COLORS) do
            if c.hex:upper() == hex:upper() then
                return Quotes.COLORS[(i % #Quotes.COLORS) + 1].hex
            end
        end
        return Quotes.COLORS[1].hex
    end

    local function openDialog()
        local dialog
        local primary_row = {
            {
                text = _("Cancel"),
                id = "close",
                callback = function()
                    UIManager:close(dialog)
                end,
            },
            {
                text = is_edit and _("Save") or _("Send"),
                is_enter_default = true,
                callback = function()
                    local fields = dialog:getFields()
                    local q_title = trim(fields[1] or "")
                    local q_desc = trim(fields[2] or "")
                    if q_title == "" then
                        self:notify(_("Enter the quote text."), 3)
                        return
                    end
                    UIManager:close(dialog)
                    local online = self:isOnline()
                    local res
                    local payload = {
                        key = target.quote_key or Quotes.hashText(q_title),
                        title = q_title,
                        description = q_desc,
                        color = selected_color,
                    }
                    if is_edit then
                        res = self.sync:updateQuote(digest, edition_id, target.feed_id, payload, {
                            book_title = book_title,
                            offline = not online,
                        })
                    else
                        res = self.sync:createQuote(digest, edition_id, payload, {
                            book_title = book_title,
                            offline = not online,
                        })
                    end
                    if res.state == "sent" then
                        self:notify(is_edit and _("Quote updated on Skoob.") or _("Quote posted to Skoob."), 3)
                        if after_fn then after_fn({ ok = true, state = "sent", feed_id = res.feed_id }) end
                    elseif res.state == "queued" then
                        self:notify(_("Quote saved to offline queue."), 3)
                        if after_fn then after_fn({ ok = true, state = "queued", feed_id = res.feed_id }) end
                    elseif res.state == "auth_failed" then
                        self:notify(_("Authentication failed. Please sign in to Skoob again."), 4)
                        if after_fn then after_fn({ ok = false, state = "auth_failed" }) end
                    else
                        self:notify(T(_("Could not save quote (HTTP %1)."), tostring(res.status or "?")), 4)
                        if after_fn then after_fn({ ok = false, state = res.state }) end
                    end
                end,
            },
        }
        local secondary_row = {
            {
                text = T(_("Color: %1"), Quotes.colorLabel(selected_color)),
                callback = function()
                    local fields = dialog:getFields()
                    current_title = tostring(fields[1] or "")
                    current_desc = tostring(fields[2] or "")
                    selected_color = nextColor(selected_color)
                    UIManager:close(dialog)
                    openDialog()
                end,
            },
        }
        if is_edit then
            secondary_row[#secondary_row + 1] = {
                text = _("Delete"),
                callback = function()
                    UIManager:close(dialog)
                    UIManager:show(ConfirmBox:new({
                        text = _("Delete this quote from Skoob?"),
                        ok_text = _("Delete"),
                        cancel_text = _("Cancel"),
                        ok_callback = function()
                            local res = self.sync:deleteQuote(digest, edition_id, target.feed_id, target.quote_key, {
                                book_title = book_title,
                                quote_text = current_title,
                                offline = not self:isOnline(),
                            })
                            if res.state == "sent" then
                                self:notify(_("Quote deleted from Skoob."), 3)
                                if after_fn then after_fn({ ok = true, deleted = true }) end
                            elseif res.state == "queued" then
                                self:notify(_("Quote deletion saved to offline queue."), 3)
                                if after_fn then after_fn({ ok = true, deleted = true, state = "queued" }) end
                            elseif res.state == "auth_failed" then
                                self:notify(_("Authentication failed. Please sign in to Skoob again."), 4)
                                if after_fn then after_fn({ ok = false, state = "auth_failed" }) end
                            else
                                self:notify(_("Could not delete quote."), 4)
                                if after_fn then after_fn({ ok = false }) end
                            end
                        end,
                    }))
                end,
            }
        end

        dialog = MultiInputDialog:new({
            title = is_edit and _("Edit quote") or _("New quote on Skoob"),
            fields = {
                {
                    text = current_title,
                    hint = _("Quote text"),
                },
                {
                    text = current_desc,
                    hint = _("Comment on the quote (optional)"),
                },
            },
            buttons = { secondary_row, primary_row },
        })
        UIManager:show(dialog)
        dialog:onShowKeyboard()
    end

    openDialog()
end

function Skoob:showQuotesPage(target)
    if not self.settings:isConnected() then
        self:notify(_("Connect your Skoob account first."), 3)
        return
    end
    target = type(target) == "table" and target or {}
    local edition_id = tonumber(target.edition_id)
    if not edition_id then
        self:notify(_("Link this book to a Skoob edition first."), 3)
        return
    end
    local digest = target.digest
    local is_linked = target.is_linked == true
    local doc_path = target.doc_path
    local book_title = target.title or ""
    local direct_from_reader = target.direct_from_reader == true

    local page_data = {
        edition_id = edition_id,
        book_title = book_title,
        local_items = {},
        remote_items = {},
        offline = not self:isOnline(),
        tab = target.tab,
    }

    local function reloadData(show_loading)
        local link = digest and self.settings:getLink(digest) or nil
        local raw_local = {}
        if digest ~= nil then
            raw_local = Quotes.extractLocalHighlights({
                ui = (digest == self.digest) and self.ui or nil,
                doc_settings = (digest == self.digest and self.ui and self.ui.doc_settings) or nil,
                doc_path = (digest ~= self.digest) and (doc_path or (link and link.doc_path)) or nil,
                default_color = self.settings:defaultQuoteColor(),
            })
        end

        local own_remote = {}
        local fetch_failed = false
        if self:isOnline() then
            page_data.offline = false
            local function fetch()
                local resp = self.api:getBookQuotes(edition_id, 1, 50)
                if resp == nil then
                    fetch_failed = true
                    return {}
                end
                local all_items = Quotes.extractRemoteQuotes(resp)
                return Quotes.filterUserQuotes(all_items, self.settings:user())
            end
            if show_loading then
                own_remote = Dialogs.withLoading(_("Loading quotes…"), fetch) or {}
            else
                own_remote = fetch()
            end
            if fetch_failed then
                self:notify(_("Could not load quotes from Skoob."), 3)
            end
        else
            page_data.offline = true
        end

        local qmap = (link and type(link.quote_map) == "table") and link.quote_map or {}
        page_data.local_items = Quotes.annotateLocalHighlights(raw_local, qmap, own_remote)
        page_data.remote_items = own_remote
        if page_data.tab == nil then
            page_data.tab = #page_data.local_items > 0 and "local" or "remote"
        end
        if self.active_hub then
            local ob = self.settings:outbox()
            self.active_hub:update({ outbox = ob, pending_count = #ob })
        end
    end

    local function afterChange()
        reloadData(false)
    end

    page_data.on_refresh = function()
        reloadData(true)
    end

    page_data.on_new = function()
        self:showQuoteEditorDialog({
            edition_id = edition_id,
            book_title = book_title,
            digest = digest,
            color = self.settings:defaultQuoteColor(),
        }, afterChange)
    end

    page_data.on_send_all = function()
        local pending = {}
        for _i, item in ipairs(page_data.local_items or {}) do
            if not item.synced and not item.skipped and not item.pending_delete then
                pending[#pending + 1] = item
            end
        end
        if #pending == 0 then
            return
        end
        UIManager:show(ConfirmBox:new({
            text = T(_("Send %1 highlight(s) to Skoob as quotes?"), tostring(#pending)),
            ok_text = _("Send all"),
            cancel_text = _("Cancel"),
            ok_callback = function()
                local sent_n, queued_n, fail_n, auth_err = 0, 0, 0, false
                local online = self:isOnline()
                Dialogs.withLoading(_("Sending quotes…"), function()
                    for _i, item in ipairs(pending) do
                        local res = self:sendHighlightAsQuote(digest, edition_id, item, {
                            book_title = book_title,
                            offline = not online,
                        })
                        if res.state == "sent" then
                            sent_n = sent_n + 1
                        elseif res.state == "queued" then
                            queued_n = queued_n + 1
                        elseif res.state == "auth_failed" then
                            auth_err = true
                            break
                        else
                            fail_n = fail_n + 1
                        end
                    end
                end)
                if auth_err then
                    self:notify(_("Authentication failed. Please sign in to Skoob again."), 4)
                elseif sent_n > 0 then
                    self:notify(T(_("%1 quote(s) sent to Skoob."), tostring(sent_n)), 3)
                elseif queued_n > 0 then
                    self:notify(T(_("%1 quote(s) saved to offline queue."), tostring(queued_n)), 3)
                elseif fail_n > 0 then
                    self:notify(_("Could not send quotes to Skoob."), 4)
                end
                afterChange()
            end,
        }))
    end

    page_data.on_local_tap = function(item)
        local include_loc = self.settings:isEnabled("quote_include_location", false)
        local is_edit = item.feed_id ~= nil and tostring(item.feed_id) ~= ""
        self:showQuoteEditorDialog({
            edition_id = edition_id,
            book_title = book_title,
            digest = digest,
            feed_id = is_edit and item.feed_id or nil,
            quote_key = item.key,
            title = item.text,
            description = (is_edit and item.remote_description ~= nil)
                and item.remote_description
                or Quotes.buildDescription(item.note, item, include_loc),
            color = (is_edit and item.remote_color) or item.color,
        }, afterChange)
    end

    page_data.on_remote_tap = function(q)
        local sheet = Dialogs.ActionsSheet:new({
            title = _("Quote"),
            actions = {
                {
                    id = "edit",
                    label = _("Edit quote"),
                    icon = "comment",
                    callback = function()
                        self:showQuoteEditorDialog({
                            edition_id = edition_id,
                            book_title = book_title,
                            digest = digest,
                            feed_id = q.id,
                            quote_key = q.key,
                            title = q.title,
                            description = q.description,
                            color = q.color,
                        }, afterChange)
                    end,
                },
                {
                    id = "delete",
                    label = _("Delete quote"),
                    icon = "close",
                    callback = function()
                        UIManager:show(ConfirmBox:new({
                            text = _("Delete this quote from Skoob?"),
                            ok_text = _("Delete"),
                            cancel_text = _("Cancel"),
                            ok_callback = function()
                                local res = self.sync:deleteQuote(digest, edition_id, q.id, q.key, {
                                    book_title = book_title,
                                    quote_text = q.title,
                                    offline = not self:isOnline(),
                                })
                                if res.state == "sent" then
                                    self:notify(_("Quote deleted from Skoob."), 3)
                                elseif res.state == "queued" then
                                    self:notify(_("Quote deletion saved to offline queue."), 3)
                                elseif res.state == "auth_failed" then
                                    self:notify(_("Authentication failed. Please sign in to Skoob again."), 4)
                                else
                                    self:notify(_("Could not delete quote."), 4)
                                end
                                afterChange()
                            end,
                        }))
                    end,
                },
            },
        })
        UIManager:show(sheet)
    end

    reloadData(true)

    if self.active_hub and not direct_from_reader then
        self.active_hub:pushPage("quotes", page_data)
    else
        self:openHub({
            return_to_reader = direct_from_reader or is_linked,
            page_stack = { { name = "quotes", data = page_data } },
            enqueue_covers = false,
        })
    end
end

function Skoob:showStatusDialog(target, after_fn)
    local link = self:currentLink()
    local is_linked = target and target.is_linked or (target == nil and link ~= nil)
    local edition_id = target and target.edition_id or (link and link.edition_id)
    local title = target and target.title or (link and link.title) or ""
    local current_status = target and target.status or (link and link.status)
    local target_digest = (is_linked and self.digest) or nil
    if target_digest == nil and edition_id ~= nil then
        local found_dg, found_link = self:findLinkByEdition(edition_id)
        if found_dg ~= nil then
            target_digest = found_dg
            link = found_link
            is_linked = true
        end
    end

    if not self.settings:isConnected() or edition_id == nil then
        self:notify(_("Link this book to a Skoob edition first."), 3)
        if after_fn then after_fn() end
        return
    end

    local picker = Dialogs.StatusPicker:new({
        book_title = title,
        current_status = current_status,
        statuses = localizedStatuses(),
        on_select = function(item)
            local saved = false
            local notify_text = nil
            if is_linked and target_digest ~= nil then
                local res = self.sync:setStatus(target_digest, item.key, {
                    offline = not self:isOnline(),
                })
                if res.state == "sent" then
                    saved = true
                    notify_text = T(_("Status updated to: %1."), item.label)
                elseif res.state == "queued" then
                    saved = true
                    notify_text = T(_("Status '%1' saved offline."), item.label)
                else
                    notify_text = _("Could not update status.")
                end
                if saved and target_digest == self.digest then
                    if item.key == "rereading" then
                        self:scheduleIntervalSync()
                    elseif item.key == "read" or item.key == "abandoned" then
                        self.interval_task = self:cancelTask(self.interval_task)
                    end
                end
            else
                if not self:isOnline() then
                    notify_text = _("Offline. Cannot update status.")
                else
                    local data = self.api:setBookStatus(edition_id, item.key)
                    if data ~= nil then
                        saved = true
                        notify_text = T(_("Status updated to: %1."), item.label)
                    else
                        notify_text = _("Could not update status.")
                    end
                end
            end
            if after_fn then after_fn(saved and { ok = true, status = item.key } or nil) end
            if notify_text then self:notify(notify_text, 3) end
        end,
        on_cancel = after_fn,
    })
    UIManager:show(picker)
end

function Skoob:showRatingDialog(custom_title, target, after_fn)
    local link = self:currentLink()
    local is_linked = target and target.is_linked or (target == nil and link ~= nil)
    local edition_id = target and target.edition_id or (link and link.edition_id)
    local title = target and target.title or (link and link.title) or ""
    local current_rating = target and target.rating or (link and link.rating) or 0
    local target_digest = (is_linked and self.digest) or nil
    if target_digest == nil and edition_id ~= nil then
        local found_dg, found_link = self:findLinkByEdition(edition_id)
        if found_dg ~= nil then
            target_digest = found_dg
            link = found_link
            is_linked = true
        end
    end

    if not self.settings:isConnected() or edition_id == nil then
        self:notify(_("Link this book to a Skoob edition first."), 3)
        if after_fn then after_fn() end
        return
    end

    local picker = Dialogs.RatingPicker:new({
        custom_title = custom_title,
        book_title = title,
        current_rating = current_rating,
        on_select = function(stars)
            local saved = false
            local notify_text = nil
            if is_linked and target_digest ~= nil then
                local res = self.sync:setRating(target_digest, stars, {
                    offline = not self:isOnline(),
                })
                if res.state == "sent" then
                    saved = true
                    notify_text = T(_("Rating saved: %1 ★."), tostring(stars))
                elseif res.state == "queued" then
                    saved = true
                    notify_text = T(_("Rating (%1 ★) saved offline."), tostring(stars))
                else
                    notify_text = _("Could not save rating.")
                end
            else
                if not self:isOnline() then
                    notify_text = _("Offline. Cannot save rating.")
                else
                    local data = self.api:setBookRating(edition_id, stars)
                    if data ~= nil then
                        saved = true
                        notify_text = T(_("Rating saved: %1 ★."), tostring(stars))
                    else
                        notify_text = _("Could not save rating.")
                    end
                end
            end
            if after_fn then after_fn(saved and { ok = true, rating = stars } or nil) end
            if notify_text then self:notify(notify_text, 3) end
        end,
        on_cancel = after_fn,
    })
    UIManager:show(picker)
end

function Skoob:showCommentUpdateDialog(after_fn)
    local link = self:currentLink()
    if not self.settings:isConnected() or link == nil then
        self:notify(_("Link this book to a Skoob edition first."), 3)
        if after_fn then after_fn() end
        return
    end

    local dialog
    dialog = InputDialog:new({
        title = _("Reading update (comment)"),
        input = "",
        input_hint = _("Optional"),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
                {
                    text = _("Send w/ spoiler"),
                    callback = function()
                        local text = trim(dialog:getInputText())
                        UIManager:close(dialog)
                        local res = self:syncCurrentBook({ force = true, text = text, is_spoiler = true, defer_notify = true })
                        if after_fn then after_fn() end
                        if res and res._notify_text then self:notify(res._notify_text, res._notify_timeout) end
                    end,
                },
                {
                    text = _("Send"),
                    is_enter_default = true,
                    callback = function()
                        local text = trim(dialog:getInputText())
                        UIManager:close(dialog)
                        local res = self:syncCurrentBook({ force = true, text = text, is_spoiler = false, defer_notify = true })
                        if after_fn then after_fn() end
                        if res and res._notify_text then self:notify(res._notify_text, res._notify_timeout) end
                    end,
                },
            },
        },
    })
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function Skoob:showSettingsDialog(after_fn)
    local data = {}
    local function refreshRows()
        data.rows = self:buildSettingsRows(refreshRows)
        if self.active_hub then
            self.active_hub:refresh()
        end
    end
    data.rows = self:buildSettingsRows(refreshRows)
    data.on_change = refreshRows

    if self.active_hub then
        local top = self.active_hub:currentPage()
        if top and top.name == "settings" then
            top.data = data
            self.active_hub:refresh()
        else
            self.active_hub:pushPage("settings", data)
        end
    else
        self:openHub({
            return_to_reader = true,
            page_stack = { { name = "settings", data = data } },
            enqueue_covers = false,
            on_close = after_fn,
        })
    end
end

function Skoob:open()
    return self:showPanel()
end

function Skoob:addToMainMenu(menu_items)
    menu_items.skoob = {
        text_func = function()
            local pending = #self.settings:outbox()
            if pending > 0 then
                return T(_("Skoob (%1 pending)"), tostring(pending))
            end
            return _("Skoob")
        end,
        sorting_hint = "tools",
        sub_item_table_func = function()
            return self:buildMenuItems()
        end,
    }
end

function Skoob:buildMenuItems()
    local items = {
        {
            text = _("Open Skoob Panel"),
            callback = function()
                self:showPanel()
            end,
        },
    }

    if not self.settings:isConnected() then
        items[#items + 1] = {
            text = _("Sign in to Skoob"),
            callback = function()
                self:showLoginDialog()
            end,
        }
        items[#items + 1] = self:settingsMenuItem()
        return items
    end

    items[#items + 1] = {
        text = T(_("Account: %1"), self:userLabel()),
        enabled = false,
    }

    if self:isReaderOpen() and self.digest ~= nil then
        local link = self:currentLink()
        if link ~= nil then
            items[#items + 1] = {
                text = T(_("Book: %1"), link.title or tostring(link.edition_id)),
                enabled = false,
            }
            items[#items + 1] = {
                text = _("Sync now"),
                callback = function()
                    self:syncCurrentBook({ force = true })
                end,
            }
            items[#items + 1] = {
                text = _("Post update with comment"),
                callback = function()
                    self:showCommentUpdateDialog()
                end,
            }
            items[#items + 1] = {
                text = T(_("Status: %1"), statusLabel(link.status)),
                callback = function()
                    self:showStatusDialog()
                end,
            }
            items[#items + 1] = {
                text = _("Reading dates"),
                callback = function()
                    self:showReadingDatesDialog({
                        edition_id = link.edition_id,
                        title = link.title,
                        is_linked = true,
                    })
                end,
            }
            items[#items + 1] = {
                text = _("Quotes"),
                callback = function()
                    self:showQuotesPage({
                        edition_id = link.edition_id,
                        title = link.title,
                        is_linked = true,
                        digest = self.digest,
                        direct_from_reader = true,
                    })
                end,
            }
            items[#items + 1] = {
                text = _("Rate book"),
                callback = function()
                    self:showRatingDialog()
                end,
            }
            items[#items + 1] = {
                text = _("Change linked edition"),
                callback = function()
                    self:showSearchDialog()
                end,
            }
            items[#items + 1] = {
                text = _("Unlink this book"),
                callback = function()
                    self:unlinkCurrentBook()
                end,
            }
        else
            items[#items + 1] = {
                text = _("Link book to Skoob"),
                callback = function()
                    self:showSearchDialog()
                end,
            }
        end
    end

    items[#items + 1] = {
        text = _("Skoob Bookshelf"),
        callback = function()
            self:showBookshelf("reading", 1)
        end,
    }
    items[#items + 1] = {
        text = _("Profile & Reading Goal"),
        callback = function()
            self:showProfile()
        end,
    }

    local pending = #self.settings:outbox()
    items[#items + 1] = {
        text = pending > 0 and T(_("Flush offline queue (%1)"), tostring(pending)) or _("Offline queue (empty)"),
        enabled = pending > 0,
        callback = function()
            self:showFlushOutbox()
        end,
    }

    items[#items + 1] = self:settingsMenuItem()

    items[#items + 1] = {
        text = _("Disconnect"),
        callback = function()
            UIManager:show(ConfirmBox:new({
                text = _("Disconnect from Skoob and clear tokens, links, and offline queue?"),
                ok_text = _("Disconnect"),
                cancel_text = _("Cancel"),
                ok_callback = function()
                    self:performDisconnect()
                end,
            }))
        end,
    }

    return items
end

function Skoob:settingsMenuItem()
    local interval_items = {}
    for _i, minutes in ipairs(SYNC_INTERVALS) do
        interval_items[#interval_items + 1] = {
            text = minutes == 0 and _("Disabled") or T(_("Every %1 min"), tostring(minutes)),
            checked_func = function()
                return self.settings:syncIntervalMinutes() == minutes
            end,
            callback = function()
                self.settings:setSyncIntervalMinutes(minutes)
                self:scheduleIntervalSync()
            end,
        }
    end

    local sub_items = {
            {
                text = _("Progress format"),
                sub_item_table = {
                    {
                        text = _("Pages (fallback %)"),
                        checked_func = function()
                            return self.settings:progressMode() == "pages"
                        end,
                        callback = function()
                            self.settings:setProgressMode("pages")
                        end,
                    },
                    {
                        text = _("Percentage (0–100%)"),
                        checked_func = function()
                            return self.settings:progressMode() == "percentage"
                        end,
                        callback = function()
                            self.settings:setProgressMode("percentage")
                        end,
                    },
                },
            },
            {
                text = _("Default shelf view"),
                sub_item_table = {
                    {
                        text = _("Grid"),
                        checked_func = function()
                            return self.settings:shelfView() == "grid"
                        end,
                        callback = function()
                            self.settings:setShelfView("grid")
                        end,
                    },
                    {
                        text = _("List"),
                        checked_func = function()
                            return self.settings:shelfView() == "list"
                        end,
                        callback = function()
                            self.settings:setShelfView("list")
                        end,
                    },
                },
            },
            {
                text = _("Auto-sync"),
                checked_func = function()
                    return self.settings:isEnabled("auto_sync", true)
                end,
                callback = function()
                    local next_val = self.settings:toggle("auto_sync", true)
                    if not next_val then
                        self.push_task = self:cancelTask(self.push_task)
                    end
                    self:scheduleIntervalSync()
                end,
            },
            {
                text = _("Mark as 'Read' at end"),
                checked_func = function()
                    return self.settings:isEnabled("finish_at_end", true)
                end,
                callback = function()
                    self.settings:toggle("finish_at_end", true)
                end,
            },
            {
                text = _("Sync reading dates"),
                checked_func = function()
                    return self.settings:isEnabled("sync_reading_dates", true)
                end,
                callback = function()
                    self.settings:toggle("sync_reading_dates", true)
                end,
            },
            {
                text = _("Sync KOReader status & rating"),
                checked_func = function()
                    return self.settings:isEnabled("sync_koreader_status", true)
                end,
                callback = function()
                    self.settings:toggle("sync_koreader_status", true)
                end,
            },
            {
                text = _("Auto-send highlights as quotes"),
                checked_func = function()
                    return self.settings:isEnabled("auto_sync_quotes", false)
                end,
                callback = function()
                    self.settings:toggle("auto_sync_quotes", false)
                end,
            },
            {
                text = _("Include page/chapter in quotes"),
                checked_func = function()
                    return self.settings:isEnabled("quote_include_location", false)
                end,
                callback = function()
                    self.settings:toggle("quote_include_location", false)
                end,
            },
            {
                text = _("Default quote color"),
                sub_item_table = (function()
                    local items = {}
                    for _i, c in ipairs(Quotes.COLORS) do
                        items[#items + 1] = {
                            text = Quotes.colorLabel(c.hex),
                            checked_func = function()
                                return self.settings:defaultQuoteColor() == c.hex:upper()
                            end,
                            callback = function()
                                self.settings:setDefaultQuoteColor(c.hex)
                            end,
                        }
                    end
                    return items
                end)(),
            },
            {
                text = _("Sync interval"),
                sub_item_table = interval_items,
            },
            {
                text = _("Update book metadata"),
                sub_item_table = {
                    {
                        text = _("Ask"),
                        checked_func = function()
                            return self.settings:metadataSyncMode() == "ask"
                        end,
                        callback = function()
                            self.settings:setMetadataSyncMode("ask")
                        end,
                    },
                    {
                        text = _("Always"),
                        checked_func = function()
                            return self.settings:metadataSyncMode() == "always"
                        end,
                        callback = function()
                            self.settings:setMetadataSyncMode("always")
                        end,
                    },
                    {
                        text = _("Never"),
                        checked_func = function()
                            return self.settings:metadataSyncMode() == "never"
                        end,
                        callback = function()
                            self.settings:setMetadataSyncMode("never")
                        end,
                    },
                },
            },
            {
                text = _("Z-Library integration"),
                checked_func = function()
                    return self.settings:isEnabled("zlibrary_enabled", false)
                end,
                callback = function()
                    local currently_on = self.settings:isEnabled("zlibrary_enabled", false)
                    if not currently_on and not SkoobZlib.isInstalled(self.ui) then
                        self:notify(_("Z-Library plugin not detected. Install and enable zlibrary.koplugin first."), 4)
                        return
                    end
                    self.settings:set("zlibrary_enabled", not currently_on)
                end,
            },
    }
    if self.settings:isEnabled("zlibrary_enabled", false) then
        sub_items[#sub_items + 1] = {
            text = _("Z-Library action"),
            sub_item_table = {
                {
                    text = _("Search results"),
                    checked_func = function()
                        return self.settings:zlibraryMode() == "search"
                    end,
                    callback = function()
                        self.settings:setZlibraryMode("search")
                    end,
                },
                {
                    text = _("Auto-download"),
                    checked_func = function()
                        return self.settings:zlibraryMode() == "download"
                    end,
                    callback = function()
                        self.settings:setZlibraryMode("download")
                    end,
                },
            },
        }
    end

    return {
        text = _("Settings"),
        sub_item_table = sub_items,
    }
end

return Skoob
