local Quotes = require("skoob_quotes")
local Stats = require("skoob_stats")

local Sync = {}
Sync.__index = Sync

local MAX_OUTBOX_ITEMS = 100

local function clamp(value, min_val, max_val)
    if value < min_val then
        return min_val
    end
    if value > max_val then
        return max_val
    end
    return value
end

local function round(value)
    return math.floor(value + 0.5)
end

local function isRetryableFailure(status, err)
    if err == "unsupported" or err == "invalid_url" then
        return false
    end
    if status == nil then
        return true
    end
    if status == 408 or status == 429 then
        return true
    end
    return status >= 500
end

local function isAuthFailure(status)
    return status == 401
end

local function trim(text)
    if type(text) ~= "string" then
        return ""
    end
    return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function defaultDate(ts)
    return os.date("%Y-%m-%d", ts)
end

function Sync.computeProgress(mode, percent, skoob_pages)
    local p = tonumber(percent) or 0
    p = clamp(p, 0, 1)

    local pages = tonumber(skoob_pages)
    if mode == "pages" and pages ~= nil and pages > 0 then
        local total = math.floor(pages)
        return "pages", clamp(round(p * total), 0, total)
    end

    return "percentage", clamp(round(p * 100), 0, 100)
end

function Sync:new(api, settings, now_fn, date_fn)
    return setmetatable({
        api = api,
        settings = settings,
        now = now_fn or os.time,
        date = date_fn or defaultDate,
    }, self)
end

function Sync:today()
    return self.date(self.now())
end

function Sync.extractRemotePercent(history_item, edition_pages)
    if type(history_item) ~= "table" then
        return nil
    end
    local h = type(history_item.history) == "table" and history_item.history or history_item
    local prog = tonumber(h.progress)
    if prog ~= nil then
        return clamp(prog / 100, 0, 1)
    end
    local read_pages = tonumber(h.read_pages)
    local total = tonumber(edition_pages)
    if read_pages ~= nil and total ~= nil and total > 0 then
        return clamp(read_pages / total, 0, 1)
    end
    return nil
end

local function normalizeEntries(remote_items)
    local out = {}
    if type(remote_items) ~= "table" then
        return out
    end
    for _i, item in ipairs(remote_items) do
        if type(item) == "table" then
            out[#out + 1] = {
                id = (item.id ~= nil and item.id ~= "") and tostring(item.id) or nil,
                started_at = Stats.parseDate(item.started_at),
                finished_at = Stats.parseDate(item.finished_at),
            }
        end
    end
    return out
end

local function entriesEqual(a, b)
    if #a ~= #b then
        return false
    end
    for i = 1, #a do
        local ea, eb = a[i], b[i]
        if ea.id ~= eb.id or ea.started_at ~= eb.started_at or ea.finished_at ~= eb.finished_at then
            return false
        end
    end
    return true
end

function Sync.mergeReadingDates(remote_items, target, opts)
    opts = type(opts) == "table" and opts or {}
    local mode = opts.mode or "sync"
    local today = opts.today
    local overwrite = opts.overwrite_existing == true

    local original = normalizeEntries(remote_items)
    local entries = {}
    for i, e in ipairs(original) do
        entries[i] = { id = e.id, started_at = e.started_at, finished_at = e.finished_at }
    end

    local target_start = target and Stats.parseDate(target.started_at) or nil
    local target_finish = target and Stats.parseDate(target.finished_at) or nil

    if mode ~= "delete_index" then
        if target_start == nil and target_finish == nil then
            return { payload = nil, entries = entries, changed = false, err = "empty" }
        end
        if target_start and target_finish and target_start > target_finish then
            return { payload = nil, entries = entries, changed = false, err = "invalid_order" }
        end
    end

    if mode == "delete_index" then
        local idx = tonumber(opts.index)
        if idx ~= nil and idx == math.floor(idx) and idx >= 1 and idx <= #entries then
            table.remove(entries, idx)
        end
    elseif mode == "replace_index" then
        local idx = tonumber(opts.index)
        if idx ~= nil and entries[idx] ~= nil then
            local e = entries[idx]
            e.started_at = target_start
            e.finished_at = target_finish
        else
            return { payload = nil, entries = entries, changed = false, err = "invalid_index" }
        end
    elseif mode == "append" then
        entries[#entries + 1] = {
            id = nil,
            started_at = target_start,
            finished_at = target_finish,
        }
    elseif mode == "reread" then
        local target_idx = nil
        for i, e in ipairs(entries) do
            if e.finished_at == nil then
                target_idx = i
                break
            end
        end
        if target_idx == nil and today then
            for i = #entries, 1, -1 do
                local e = entries[i]
                if e.started_at == today and (e.finished_at == nil or e.finished_at == today) then
                    target_idx = i
                    break
                end
            end
        end
        if target_idx ~= nil then
            local e = entries[target_idx]
            if target_start ~= nil then
                e.started_at = target_start
            end
            if target_finish ~= nil then
                e.finished_at = target_finish
            end
            if e.started_at and e.finished_at and e.started_at > e.finished_at then
                if target_start ~= nil and target_finish == nil then
                    e.finished_at = nil
                else
                    e.started_at = e.finished_at
                end
            end
        else
            entries[#entries + 1] = {
                id = nil,
                started_at = target_start,
                finished_at = target_finish,
            }
        end
    else
        -- mode == "sync"
        if #entries == 0 then
            entries[1] = {
                id = nil,
                started_at = target_start,
                finished_at = target_finish,
            }
        else
            local target_idx = nil
            for i, e in ipairs(entries) do
                if e.finished_at == nil then
                    target_idx = i
                    break
                end
            end
            if target_idx == nil and today then
                for i = #entries, 1, -1 do
                    local e = entries[i]
                    if e.started_at == today or e.finished_at == today then
                        target_idx = i
                        break
                    end
                end
            end
            if target_idx == nil then
                target_idx = #entries
            end
            local e = entries[target_idx]
            if overwrite then
                if target_start ~= nil then
                    e.started_at = target_start
                end
                if target_finish ~= nil then
                    e.finished_at = target_finish
                end
                if e.started_at and e.finished_at and e.started_at > e.finished_at then
                    if target_start ~= nil and target_finish == nil then
                        e.finished_at = nil
                    else
                        e.started_at = e.finished_at
                    end
                end
            else
                if target_start ~= nil and (e.started_at == nil or (today and e.started_at == today and target_start < today)) then
                    e.started_at = target_start
                end
                if target_finish ~= nil and (e.finished_at == nil or (today and e.finished_at == today)) then
                    e.finished_at = target_finish
                end
                if e.started_at and e.finished_at and e.started_at > e.finished_at then
                    e.started_at = e.finished_at
                end
            end
        end
    end

    local changed = not entriesEqual(original, entries)
    local payload = {}
    for i, e in ipairs(entries) do
        local item = {}
        if e.id ~= nil and e.id ~= "" then
            item.id = e.id
        end
        if e.started_at ~= nil then
            item.started_at = Stats.toSkoobIso(e.started_at)
        end
        if e.finished_at ~= nil then
            item.finished_at = Stats.toSkoobIso(e.finished_at)
        end
        payload[i] = item
    end

    return {
        payload = payload,
        entries = entries,
        changed = changed,
        err = nil,
    }
end

function Sync:queueOp(op)
    local queue = self.settings:outbox()
    local next_queue = {}
    local deferred_dates = {}

    if op.type == "quote_delete" then
        local cancelled_create = false
        local link = op.digest and self.settings:getLink(op.digest) or nil
        local q_entry = link and type(link.quote_map) == "table" and op.quote_key and link.quote_map[op.quote_key] or nil
        local has_remote_id = type(q_entry) == "table" and q_entry.feed_id ~= nil and q_entry.feed_id ~= ""
        for _i, existing in ipairs(queue) do
            local same_edition = tostring(existing.edition_id) == tostring(op.edition_id)
            if same_edition and existing.type == "quote_create" and op.quote_key and existing.quote_key == op.quote_key then
                cancelled_create = true
            elseif same_edition and (existing.type == "quote_update" or existing.type == "quote_delete")
                and op.feed_id ~= nil and tostring(existing.feed_id) == tostring(op.feed_id) then
                -- superseded by delete
            else
                next_queue[#next_queue + 1] = existing
            end
        end
        if not cancelled_create or has_remote_id then
            next_queue[#next_queue + 1] = op
        end
        op._cancelled_local_only = cancelled_create and not has_remote_id
    elseif op.type == "quote_update" then
        local updated_create = false
        for _i, existing in ipairs(queue) do
            local same_edition = tostring(existing.edition_id) == tostring(op.edition_id)
            if same_edition and existing.type == "quote_create" and op.quote_key and existing.quote_key == op.quote_key then
                existing.quote_title = op.quote_title
                existing.quote_description = op.quote_description
                existing.color = op.color
                existing.text = op.text
                next_queue[#next_queue + 1] = existing
                updated_create = true
            elseif same_edition and existing.type == "quote_update"
                and op.feed_id ~= nil and tostring(existing.feed_id) == tostring(op.feed_id) then
                -- replaced by newer update
            else
                next_queue[#next_queue + 1] = existing
            end
        end
        if not updated_create then
            next_queue[#next_queue + 1] = op
        end
        op._merged_into_create = updated_create
    elseif op.type == "quote_create" then
        for _i, existing in ipairs(queue) do
            local same_edition = tostring(existing.edition_id) == tostring(op.edition_id)
            if same_edition and existing.type == "quote_create" and op.quote_key and existing.quote_key == op.quote_key then
                -- replaced by newer create
            else
                next_queue[#next_queue + 1] = existing
            end
        end
        next_queue[#next_queue + 1] = op
    elseif op.type == "reading_dates" and (op.mode == "sync" or op.mode == "reread" or op.mode == nil) then
        local merged_op = {}
        for k, v in pairs(op) do
            merged_op[k] = v
        end
        for _i, existing in ipairs(queue) do
            local same_target = existing.type == "reading_dates"
                and tostring(existing.edition_id) == tostring(op.edition_id)
                and (existing.mode or "sync") == (op.mode or "sync")
            if same_target then
                local next_s = op.started_at or existing.started_at
                local next_f = op.finished_at or existing.finished_at
                if next_s and next_f and next_s > next_f then
                    next_s = op.started_at
                    next_f = op.finished_at
                end
                merged_op.started_at = next_s
                merged_op.finished_at = next_f
                merged_op.overwrite_existing = (op.overwrite_existing == true) or (existing.overwrite_existing == true)
                merged_op.title = op.title or existing.title
            else
                next_queue[#next_queue + 1] = existing
            end
        end
        next_queue[#next_queue + 1] = merged_op
    else
        local is_reread_status = op.type == "status" and op.status == "rereading"
        for _i, existing in ipairs(queue) do
            local same_edition = tostring(existing.edition_id) == tostring(op.edition_id)
            local same_target = existing.type == op.type and same_edition
            local should_replace = same_target
                and not (op.type == "progress" and op.text ~= nil and op.text ~= "")
                and not (existing.type == "progress" and existing.text ~= nil and existing.text ~= "")
            if should_replace then
                -- replaced by newer op
            elseif is_reread_status and existing.type == "reading_dates" and same_edition and (existing.mode or "sync") ~= "reread" then
                -- discard old reading_dates superseded by reread
            elseif (op.type == "status" or op.type == "progress") and existing.type == "reading_dates" and same_edition then
                if not is_reread_status and not (op.type == "progress" and existing.finished_at ~= nil) then
                    deferred_dates[#deferred_dates + 1] = existing
                else
                    next_queue[#next_queue + 1] = existing
                end
            else
                next_queue[#next_queue + 1] = existing
            end
        end
        next_queue[#next_queue + 1] = op
        for _i, d_op in ipairs(deferred_dates) do
            next_queue[#next_queue + 1] = d_op
        end
    end

    while #next_queue > MAX_OUTBOX_ITEMS do
        local evicted = table.remove(next_queue, 1)
        if evicted and evicted.type == "quote_create" then
            self:removeQuoteFromMap(evicted.digest, evicted.quote_key, evicted.feed_id)
        end
    end

    self.settings:setOutbox(next_queue)
end

function Sync:recordReadingDatesSynced(digest, entries, target_dates)
    local link = self.settings:getLink(digest)
    if link == nil then
        return
    end
    if type(entries) == "table" then
        link.reading_dates = entries
        local latest = entries[#entries]
        link.started_at = latest and latest.started_at or nil
        link.finished_at = latest and latest.finished_at or nil
    end
    if type(target_dates) == "table" and target_dates.started_at ~= nil and target_dates.started_at ~= "" then
        link.started_at_synced = target_dates.started_at
    end
    link.synced_at = self.now()
    self.settings:setLink(digest, link)
end

function Sync:recordProgressSynced(digest, progress_type, progress_value, history_id, is_comment, percent, allow_regression)
    local link = self.settings:getLink(digest)
    if link == nil then
        return
    end
    link.last_progress_type = progress_type
    link.last_progress_value = progress_value
    if type(percent) == "number" then
        local p = clamp(percent, 0, 1)
        if allow_regression or link.status == "rereading" then
            link.remote_progress_pct = p
        else
            link.remote_progress_pct = math.max(tonumber(link.remote_progress_pct) or 0, p)
        end
    end
    link.synced_at = self.now()
    if not is_comment and history_id ~= nil and history_id ~= "" then
        link.history_entry = {
            id = tostring(history_id),
            date = self:today(),
        }
    end
    self.settings:setLink(digest, link)
end

function Sync:recordStatusSynced(digest, status, since_date)
    local link = self.settings:getLink(digest)
    if link == nil then
        return
    end
    link.status = status
    if status == "rereading" then
        link.last_progress_type = nil
        link.last_progress_value = nil
        link.remote_progress_pct = nil
        link.history_entry = nil
        link.synced_finished = nil
        link.started_at_synced = nil
        link.reread_since = since_date or self:today()
    elseif status == "read" then
        link.synced_finished = true
    end
    link.synced_at = self.now()
    self.settings:setLink(digest, link)
end

function Sync:recordRatingSynced(digest, rating)
    local link = self.settings:getLink(digest)
    if link == nil then
        return
    end
    link.rating = tonumber(rating)
    link.synced_at = self.now()
    self.settings:setLink(digest, link)
end

function Sync:latestHistoryId(edition_id, timeout)
    if type(self.api.getBookHistory) ~= "function" then
        return nil
    end
    local hist = self.api:getBookHistory(edition_id, 1, 1, timeout)
    if type(hist) == "table" and type(hist.items) == "table" and hist.items[1] ~= nil then
        return hist.items[1].id
    end
    return nil
end

function Sync:sendProgressSmart(digest, link, op, timeout, api_options)
    local has_comment = op.text ~= nil and op.text ~= ""
    local today = self:today()
    local entry = link.history_entry
    local can_update = not has_comment
        and type(self.api.updateHistory) == "function"
        and type(entry) == "table"
        and entry.date == today
        and type(entry.id) == "string"
        and entry.id ~= ""

    if can_update then
        local data, status, err = self.api:updateHistory(
            entry.id,
            op.edition_id,
            op.progress_type,
            op.progress_value,
            nil,
            nil,
            timeout,
            api_options
        )
        if data ~= nil then
            return data, status, err, entry.id, true
        end
        if status ~= 404 and status ~= 400 then
            return nil, status, err, nil, false
        end
        link.history_entry = nil
        self.settings:setLink(digest, link)
    end

    local data, status, err = self.api:postHistory(
        op.edition_id,
        op.progress_type,
        op.progress_value,
        op.text,
        op.is_spoiler,
        timeout,
        api_options
    )
    if data ~= nil then
        local new_id = nil
        if not has_comment and not (api_options and api_options.skip_history_lookup) then
            new_id = self:latestHistoryId(op.edition_id, timeout)
        end
        return data, status, err, new_id, false
    end

    return nil, status, err, nil, false
end

function Sync:sendProgressWithAutoReading(digest, link, op, timeout, api_options)
    local moved_to_reading = false
    local function promoteToReading()
        if type(self.api.setBookStatus) ~= "function" then
            return false, nil, nil
        end
        local st_data, st_status, st_err = self.api:setBookStatus(op.edition_id, "reading", timeout, api_options)
        if st_data ~= nil then
            self:recordStatusSynced(digest, "reading")
            local refreshed = self.settings:getLink(digest)
            if type(refreshed) == "table" then
                link = refreshed
            end
            link.status = "reading"
            moved_to_reading = true
            return true, st_status, nil
        end
        return false, st_status, st_err
    end

    if link.status == "want_to_read" then
        local promoted, st_status, st_err = promoteToReading()
        if not promoted and (isAuthFailure(st_status) or isRetryableFailure(st_status, st_err)) then
            return nil, st_status, st_err, nil, false, false
        end
    end

    local data, status, err, history_id, updated = self:sendProgressSmart(
        digest,
        link,
        op,
        timeout,
        api_options
    )

    if data == nil and status == 404 and not moved_to_reading
        and link.status ~= "rereading" and link.status ~= "read" then
        local promoted = promoteToReading()
        if promoted then
            data, status, err, history_id, updated = self:sendProgressSmart(
                digest,
                link,
                op,
                timeout,
                api_options
            )
        end
    end

    return data, status, err, history_id, updated, moved_to_reading
end

function Sync:sendReadingDates(op, timeout, api_options)
    if type(self.api.getReadingDates) ~= "function" or type(self.api.setReadingDates) ~= "function" then
        return nil, nil, "unsupported", nil, false
    end

    local resp, status, err = self.api:getReadingDates(op.edition_id, timeout, api_options)
    local remote_items = {}
    if resp ~= nil then
        if type(resp) == "table" and type(resp.items) == "table" then
            remote_items = resp.items
        elseif type(resp) == "table" and type(resp.dates) == "table" then
            remote_items = resp.dates
        elseif type(resp) == "table" and resp[1] ~= nil then
            remote_items = resp
        end
    elseif status == 404 then
        remote_items = {}
    else
        return nil, status, err, nil, false
    end

    local merged = Sync.mergeReadingDates(remote_items, {
        started_at = op.started_at,
        finished_at = op.finished_at,
    }, {
        mode = op.mode or "sync",
        index = op.index,
        today = self:today(),
        overwrite_existing = op.overwrite_existing == true,
    })

    if merged.err ~= nil then
        return nil, 400, merged.err, nil, false
    end

    if not merged.changed then
        self:recordReadingDatesSynced(op.digest, merged.entries, op)
        return {}, 200, nil, merged.entries, true
    end

    local put_data, put_status, put_err = self.api:setReadingDates(op.edition_id, merged.payload, timeout, api_options)
    if put_data ~= nil then
        self:recordReadingDatesSynced(op.digest, merged.entries, op)
        return put_data, put_status, nil, merged.entries, false
    end

    return nil, put_status, put_err, nil, false
end

function Sync:syncReadingDates(digest, dates, opts)
    opts = opts or {}
    local link = self.settings:getLink(digest)
    if link == nil or link.edition_id == nil then
        return { state = "unlinked" }
    end

    if type(self.api.getReadingDates) ~= "function" or type(self.api.setReadingDates) ~= "function" then
        return { state = "unsupported" }
    end

    local op = {
        type = "reading_dates",
        digest = digest,
        edition_id = link.edition_id,
        title = link.title,
        started_at = dates and Stats.parseDate(dates.started_at) or nil,
        finished_at = dates and Stats.parseDate(dates.finished_at) or nil,
        mode = opts.mode or "sync",
        index = opts.index,
        overwrite_existing = opts.overwrite_existing == true,
        created_at = self.now(),
    }

    if opts.offline then
        self:queueOp(op)
        return { state = "queued", started_at = op.started_at, finished_at = op.finished_at }
    end

    local data, status, err, entries, unchanged = self:sendReadingDates(op, opts.timeout, opts.api_options)
    if data ~= nil then
        if unchanged then
            return { state = "unchanged", entries = entries, started_at = op.started_at, finished_at = op.finished_at }
        end
        return { state = "sent", entries = entries, status = status, started_at = op.started_at, finished_at = op.finished_at }
    end

    if isAuthFailure(status) then
        self:queueOp(op)
        return { state = "auth_failed", status = status, err = err }
    end

    if isRetryableFailure(status, err) then
        self:queueOp(op)
        return { state = "queued", status = status, err = err, started_at = op.started_at, finished_at = op.finished_at }
    end

    return { state = "rejected", status = status, err = err }
end

function Sync:syncFinishedBook(digest, opts)
    opts = opts or {}
    local link = self.settings:getLink(digest)
    if link == nil or link.edition_id == nil then
        return { state = "unlinked" }
    end

    local effective_mode = opts.mode or (link.status == "rereading" and "reread" or "sync")
    local status_res = nil
    if link.status ~= "read" or opts.force_status then
        status_res = self:setStatus(digest, "read", {
            offline = opts.offline,
            timeout = opts.timeout,
            api_options = opts.api_options,
        })
        if status_res.state == "auth_failed" or status_res.state == "rejected" then
            return { state = status_res.state, status_res = status_res }
        end
    end

    local dates_res = nil
    local has_dates = (opts.started_at ~= nil and opts.started_at ~= "")
        or (opts.finished_at ~= nil and opts.finished_at ~= "")
    if opts.sync_dates ~= false and has_dates then
        dates_res = self:syncReadingDates(digest, {
            started_at = opts.started_at,
            finished_at = opts.finished_at,
        }, {
            mode = effective_mode,
            overwrite_existing = true,
            offline = opts.offline,
            timeout = opts.timeout,
            api_options = opts.api_options,
        })
        if dates_res.state == "auth_failed" then
            return { state = "auth_failed", status_res = status_res, dates_res = dates_res }
        end
    end

    local rating_res = nil
    local rating_num = tonumber(opts.rating)
    if rating_num ~= nil and rating_num >= 1 and rating_num <= 5 then
        local refreshed_link = self.settings:getLink(digest) or link
        if not refreshed_link.rating or tonumber(refreshed_link.rating) == 0 then
            rating_res = self:setRating(digest, rating_num, {
                offline = opts.offline,
                timeout = opts.timeout,
                api_options = opts.api_options,
            })
        end
    end

    local dates_rejected = dates_res ~= nil and dates_res.state == "rejected"
    if not dates_rejected then
        local final_link = self.settings:getLink(digest)
        if final_link ~= nil then
            final_link.synced_finished = true
            self.settings:setLink(digest, final_link)
        end
    end

    local state = "sent"
    if (status_res and status_res.state == "queued")
        or (dates_res and dates_res.state == "queued")
        or (rating_res and rating_res.state == "queued") then
        state = "queued"
    elseif dates_rejected then
        state = "partial"
    elseif (status_res == nil)
        and (dates_res == nil or dates_res.state == "unchanged")
        and (rating_res == nil or rating_res.state == "unchanged") then
        state = "unchanged"
    end

    return {
        state = state,
        status_res = status_res,
        dates_res = dates_res,
        rating_res = rating_res,
    }
end

function Sync:pushProgress(digest, percent, opts)
    opts = opts or {}
    local link = self.settings:getLink(digest)
    if link == nil or link.edition_id == nil then
        return { state = "unlinked" }
    end

    if opts.auto and (link.status == "read" or link.status == "abandoned") then
        return { state = "skipped_finished", status = link.status }
    end

    local p = clamp(tonumber(percent) or 0, 0, 1)
    local mode = opts.mode or self.settings:progressMode()
    local progress_type, progress_value = Sync.computeProgress(mode, p, link.pages)
    local clean_text = trim(opts.text)
    local has_comment = clean_text ~= ""

    if link.status ~= "rereading" and not has_comment and not opts.allow_regression then
        local regressed_local = link.last_progress_type == progress_type
            and link.last_progress_value ~= nil
            and progress_value < link.last_progress_value
        local regressed_remote = tonumber(link.remote_progress_pct) ~= nil
            and (p + 0.005) < tonumber(link.remote_progress_pct)
        if regressed_local or regressed_remote then
            return {
                state = "regressed",
                progress_type = progress_type,
                progress_value = progress_value,
                remote_pct = tonumber(link.remote_progress_pct),
                last_value = link.last_progress_value,
            }
        end
    end

    if not opts.force and not has_comment
        and link.last_progress_type == progress_type
        and link.last_progress_value == progress_value then
        return { state = "unchanged", progress_type = progress_type, progress_value = progress_value }
    end

    local op = {
        type = "progress",
        digest = digest,
        edition_id = link.edition_id,
        title = link.title,
        progress_type = progress_type,
        progress_value = progress_value,
        percent = p,
        allow_regression = opts.allow_regression == true,
        text = has_comment and clean_text or nil,
        is_spoiler = opts.is_spoiler,
        created_at = self.now(),
    }

    if opts.offline then
        self:queueOp(op)
        return { state = "queued", progress_type = progress_type, progress_value = progress_value }
    end

    local data, status, err, history_id, updated, moved_to_reading = self:sendProgressWithAutoReading(
        digest,
        link,
        op,
        opts.timeout,
        opts.api_options
    )

    if data ~= nil then
        self:recordProgressSynced(digest, progress_type, progress_value, history_id, has_comment, p, opts.allow_regression)
        return {
            state = "sent",
            progress_type = progress_type,
            progress_value = progress_value,
            status = status,
            updated = updated,
            moved_to_reading = moved_to_reading,
        }
    end

    if isAuthFailure(status) then
        self:queueOp(op)
        return { state = "auth_failed", status = status, err = err }
    end

    if isRetryableFailure(status, err) then
        self:queueOp(op)
        return { state = "queued", status = status, err = err, progress_type = progress_type, progress_value = progress_value }
    end

    return { state = "rejected", status = status, err = err }
end

function Sync:setStatus(digest, book_status, opts)
    opts = opts or {}
    local link = self.settings:getLink(digest)
    if link == nil or link.edition_id == nil then
        return { state = "unlinked" }
    end

    local op = {
        type = "status",
        digest = digest,
        edition_id = link.edition_id,
        title = link.title,
        status = book_status,
        created_at = self.now(),
    }

    if opts.offline then
        self:queueOp(op)
        return { state = "queued", book_status = book_status }
    end

    local data, status, err = self.api:setBookStatus(op.edition_id, op.status, opts.timeout, opts.api_options)
    if data ~= nil then
        self:recordStatusSynced(digest, book_status)
        return { state = "sent", book_status = book_status, status = status }
    end

    if isAuthFailure(status) then
        self:queueOp(op)
        return { state = "auth_failed", status = status, err = err }
    end

    if isRetryableFailure(status, err) then
        self:queueOp(op)
        return { state = "queued", status = status, err = err, book_status = book_status }
    end

    return { state = "rejected", status = status, err = err }
end

function Sync:setRating(digest, rating, opts)
    opts = opts or {}
    local link = self.settings:getLink(digest)
    if link == nil or link.edition_id == nil then
        return { state = "unlinked" }
    end

    local num = clamp(tonumber(rating) or 0, 0, 5)
    local op = {
        type = "rating",
        digest = digest,
        edition_id = link.edition_id,
        title = link.title,
        rating = num,
        created_at = self.now(),
    }

    if opts.offline then
        self:queueOp(op)
        return { state = "queued", rating = num }
    end

    local data, status, err = self.api:setBookRating(op.edition_id, op.rating, opts.timeout, opts.api_options)
    if data ~= nil then
        self:recordRatingSynced(digest, num)
        return { state = "sent", rating = num, status = status }
    end

    if isAuthFailure(status) then
        self:queueOp(op)
        return { state = "auth_failed", status = status, err = err }
    end

    if isRetryableFailure(status, err) then
        self:queueOp(op)
        return { state = "queued", status = status, err = err, rating = num }
    end

    return { state = "rejected", status = status, err = err }
end

function Sync:recordQuoteSynced(digest, quote_key, feed_id, text, color, pending)
    if not digest then
        return
    end
    local link = self.settings:getLink(digest)
    if link == nil then
        return
    end
    local key = quote_key or Quotes.hashText(text)
    if not key then
        return
    end
    if type(link.quote_map) ~= "table" then
        link.quote_map = {}
    end
    link.quote_map[key] = {
        feed_id = (feed_id ~= nil and feed_id ~= "") and tostring(feed_id) or nil,
        color = color,
        pending = pending == true or nil,
        synced_at = self.now(),
    }
    self.settings:setLink(digest, link)
end

function Sync:removeQuoteFromMap(digest, quote_key, feed_id)
    if not digest then
        return
    end
    local link = self.settings:getLink(digest)
    if link == nil or type(link.quote_map) ~= "table" then
        return
    end
    local changed = false
    if quote_key and link.quote_map[quote_key] ~= nil then
        link.quote_map[quote_key] = nil
        changed = true
    end
    if feed_id ~= nil and tostring(feed_id) ~= "" then
        local fid = tostring(feed_id)
        for k, entry in pairs(link.quote_map) do
            if type(entry) == "table" and tostring(entry.feed_id) == fid then
                link.quote_map[k] = nil
                changed = true
            end
        end
    end
    if changed then
        self.settings:setLink(digest, link)
    end
end

function Sync:resolveCreatedQuoteId(resp, edition_id, quote_title, timeout, api_options)
    if type(resp) == "table" then
        local direct = resp.id or resp.id_feed_book_options or resp.feed_id
        if direct ~= nil and tostring(direct) ~= "" then
            return tostring(direct)
        end
        if type(resp.message) == "string" and resp.message:match("^%s*{") then
            local ok_j, json = pcall(require, "json")
            if ok_j and json and json.decode then
                local ok_d, decoded = pcall(json.decode, resp.message)
                if ok_d and type(decoded) == "table" then
                    local mid = decoded.id or decoded.id_feed_book_options or decoded.feed_id
                    if mid ~= nil and tostring(mid) ~= "" then
                        return tostring(mid)
                    end
                end
            end
        end
    end
    if type(self.api.getBookQuotes) ~= "function" then
        return nil
    end
    local user = self.settings:user()
    for page = 1, 3 do
        local list_resp = self.api:getBookQuotes(edition_id, page, 50, timeout, api_options)
        if list_resp == nil then
            return nil
        end
        local items = Quotes.extractRemoteQuotes(list_resp)
        if #items == 0 then
            return nil
        end
        local match = Quotes.findMatchingQuote(items, quote_title, user)
        if match and match.id then
            return match.id
        end
        if #items < 50 then
            return nil
        end
    end
    return nil
end

function Sync:createQuote(digest, edition_id, quote_data, opts)
    opts = opts or {}
    if edition_id == nil then
        return { state = "unlinked" }
    end
    if type(self.api.createBookQuote) ~= "function" then
        return { state = "unsupported" }
    end

    local title = Quotes.normalizeText(quote_data and quote_data.title)
    if title == "" then
        return { state = "invalid", err = "empty_title" }
    end
    local description = Quotes.normalizeText(quote_data and quote_data.description)
    local color = Quotes.normalizeColor(quote_data and quote_data.color, self.settings:defaultQuoteColor())
    local quote_key = (quote_data and quote_data.key) or Quotes.hashText(title)
    local link = digest and self.settings:getLink(digest) or nil
    local op = {
        type = "quote_create",
        digest = digest,
        edition_id = tonumber(edition_id),
        title = opts.book_title or (link and link.title) or ("#" .. tostring(edition_id)),
        quote_key = quote_key,
        quote_title = title,
        quote_description = description,
        color = color,
        text = title,
        created_at = self.now(),
    }

    if opts.offline then
        self:queueOp(op)
        self:recordQuoteSynced(digest, quote_key, nil, title, color, true)
        return { state = "queued", quote_key = quote_key, color = color }
    end

    local data, status, err = self.api:createBookQuote(op.edition_id, op.quote_title, op.quote_description, op.color, opts.timeout, opts.api_options)
    if data ~= nil then
        local feed_id = nil
        if not (opts.api_options and opts.api_options.skip_quote_lookup) then
            feed_id = self:resolveCreatedQuoteId(data, op.edition_id, op.quote_title, opts.timeout, opts.api_options)
        end
        self:recordQuoteSynced(digest, quote_key, feed_id, op.quote_title, op.color, false)
        return { state = "sent", feed_id = feed_id, quote_key = quote_key, color = op.color, status = status }
    end

    if isAuthFailure(status) then
        self:queueOp(op)
        self:recordQuoteSynced(digest, quote_key, nil, title, color, true)
        return { state = "auth_failed", status = status, err = err }
    end

    if isRetryableFailure(status, err) then
        self:queueOp(op)
        self:recordQuoteSynced(digest, quote_key, nil, title, color, true)
        return { state = "queued", status = status, err = err, quote_key = quote_key, color = color }
    end

    return { state = "rejected", status = status, err = err }
end

function Sync:updateQuote(digest, edition_id, feed_id, quote_data, opts)
    opts = opts or {}
    if edition_id == nil or feed_id == nil or tostring(feed_id) == "" then
        return { state = "invalid", err = "missing_id" }
    end
    if type(self.api.updateBookQuote) ~= "function" then
        return { state = "unsupported" }
    end

    local title = Quotes.normalizeText(quote_data and quote_data.title)
    if title == "" then
        return { state = "invalid", err = "empty_title" }
    end
    local description = Quotes.normalizeText(quote_data and quote_data.description)
    local color = Quotes.normalizeColor(quote_data and quote_data.color, self.settings:defaultQuoteColor())
    local quote_key = (quote_data and quote_data.key) or Quotes.hashText(title)
    local link = digest and self.settings:getLink(digest) or nil
    local op = {
        type = "quote_update",
        digest = digest,
        edition_id = tonumber(edition_id),
        feed_id = tostring(feed_id),
        title = opts.book_title or (link and link.title) or ("#" .. tostring(edition_id)),
        quote_key = quote_key,
        quote_title = title,
        quote_description = description,
        color = color,
        text = title,
        created_at = self.now(),
    }

    if opts.offline then
        self:queueOp(op)
        local stored_fid = op.feed_id
        if op._merged_into_create then
            stored_fid = nil
        end
        op._merged_into_create = nil
        self:recordQuoteSynced(digest, quote_key, stored_fid, title, color, true)
        return { state = "queued", feed_id = stored_fid, quote_key = quote_key, color = color }
    end

    local data, status, err = self.api:updateBookQuote(op.feed_id, op.edition_id, op.quote_title, op.quote_description, op.color, opts.timeout, opts.api_options)
    if data ~= nil then
        self:recordQuoteSynced(digest, quote_key, op.feed_id, title, color, false)
        return { state = "sent", feed_id = op.feed_id, quote_key = quote_key, color = color, status = status }
    end

    if isAuthFailure(status) then
        self:queueOp(op)
        self:recordQuoteSynced(digest, quote_key, op.feed_id, title, color, true)
        return { state = "auth_failed", status = status, err = err }
    end

    if isRetryableFailure(status, err) then
        self:queueOp(op)
        self:recordQuoteSynced(digest, quote_key, op.feed_id, title, color, true)
        return { state = "queued", status = status, err = err, feed_id = op.feed_id }
    end

    return { state = "rejected", status = status, err = err }
end

function Sync:deleteQuote(digest, edition_id, feed_id, quote_key, opts)
    opts = opts or {}
    if edition_id == nil or feed_id == nil or tostring(feed_id) == "" then
        return { state = "invalid", err = "missing_id" }
    end
    if type(self.api.deleteBookQuote) ~= "function" then
        return { state = "unsupported" }
    end

    local link = digest and self.settings:getLink(digest) or nil
    local op = {
        type = "quote_delete",
        digest = digest,
        edition_id = tonumber(edition_id),
        feed_id = tostring(feed_id),
        title = opts.book_title or (link and link.title) or ("#" .. tostring(edition_id)),
        quote_key = quote_key,
        text = opts.quote_text,
        created_at = self.now(),
    }

    local function markPendingDelete()
        if not digest then
            return
        end
        local l = self.settings:getLink(digest)
        if l == nil then
            return
        end
        if type(l.quote_map) ~= "table" then
            l.quote_map = {}
        end
        local key = quote_key or Quotes.hashText(opts.quote_text)
        if key then
            local prev = type(l.quote_map[key]) == "table" and l.quote_map[key] or {}
            prev.feed_id = prev.feed_id or op.feed_id
            prev.pending = true
            prev.pending_delete = true
            l.quote_map[key] = prev
            self.settings:setLink(digest, l)
        end
    end

    if opts.offline then
        self:queueOp(op)
        if op._cancelled_local_only then
            self:removeQuoteFromMap(digest, quote_key, op.feed_id)
        else
            markPendingDelete()
        end
        op._cancelled_local_only = nil
        return { state = "queued", feed_id = op.feed_id }
    end

    local data, status, err = self.api:deleteBookQuote(op.edition_id, op.feed_id, opts.timeout, opts.api_options)
    if data ~= nil or status == 404 then
        self:removeQuoteFromMap(digest, quote_key, op.feed_id)
        return { state = "sent", feed_id = op.feed_id, status = status }
    end

    if isAuthFailure(status) then
        self:queueOp(op)
        if op._cancelled_local_only then
            self:removeQuoteFromMap(digest, quote_key, op.feed_id)
        else
            markPendingDelete()
        end
        op._cancelled_local_only = nil
        return { state = "auth_failed", status = status, err = err }
    end

    if isRetryableFailure(status, err) then
        self:queueOp(op)
        if op._cancelled_local_only then
            self:removeQuoteFromMap(digest, quote_key, op.feed_id)
        else
            markPendingDelete()
        end
        op._cancelled_local_only = nil
        return { state = "queued", status = status, err = err, feed_id = op.feed_id }
    end

    return { state = "rejected", status = status, err = err }
end

function Sync:flushOutbox(opts)
    opts = opts or {}
    local raw_queue = self.settings:outbox()
    if #raw_queue == 0 then
        return { sent = 0, remaining = 0, dropped = 0, auth_failed = false }
    end
    local queue = {}
    for i = 1, #raw_queue do
        queue[i] = raw_queue[i]
    end
    local initial_len = #queue

    local sent = 0
    local dropped = 0
    local auth_failed = false
    local remaining = {}

    for i, op in ipairs(queue) do
        local data, status, op_err
        if op.type == "progress" then
            local link = self.settings:getLink(op.digest) or { edition_id = op.edition_id }
            local has_comment = op.text ~= nil and op.text ~= ""
            local history_id
            data, status, op_err, history_id = self:sendProgressWithAutoReading(op.digest, link, op, opts.timeout)
            if data ~= nil then
                self:recordProgressSynced(op.digest, op.progress_type, op.progress_value, history_id, has_comment, op.percent, op.allow_regression)
            end
        elseif op.type == "status" then
            data, status, op_err = self.api:setBookStatus(op.edition_id, op.status, opts.timeout)
            if data ~= nil then
                local since_date = op.created_at and self.date(op.created_at) or nil
                self:recordStatusSynced(op.digest, op.status, since_date)
            end
        elseif op.type == "rating" then
            data, status, op_err = self.api:setBookRating(op.edition_id, op.rating, opts.timeout)
            if data ~= nil then
                self:recordRatingSynced(op.digest, op.rating)
            end
        elseif op.type == "reading_dates" then
            data, status, op_err = self:sendReadingDates(op, opts.timeout)
        elseif op.type == "quote_create" then
            data, status, op_err = self.api:createBookQuote(op.edition_id, op.quote_title, op.quote_description, op.color, opts.timeout)
            if data ~= nil then
                local feed_id = self:resolveCreatedQuoteId(data, op.edition_id, op.quote_title, opts.timeout)
                self:recordQuoteSynced(op.digest, op.quote_key, feed_id, op.quote_title, op.color, false)
            end
        elseif op.type == "quote_update" then
            data, status, op_err = self.api:updateBookQuote(op.feed_id, op.edition_id, op.quote_title, op.quote_description, op.color, opts.timeout)
            if data ~= nil then
                self:recordQuoteSynced(op.digest, op.quote_key, op.feed_id, op.quote_title, op.color, false)
            end
        elseif op.type == "quote_delete" then
            data, status, op_err = self.api:deleteBookQuote(op.edition_id, op.feed_id, opts.timeout)
            if data ~= nil or status == 404 then
                data = data or {}
                self:removeQuoteFromMap(op.digest, op.quote_key, op.feed_id)
            end
        else
            dropped = dropped + 1
            data = true
        end

        if data ~= nil then
            if op.type == "progress" or op.type == "status" or op.type == "rating" or op.type == "reading_dates"
                or op.type == "quote_create" or op.type == "quote_update" or op.type == "quote_delete" then
                sent = sent + 1
            end
        elseif isAuthFailure(status) then
            auth_failed = true
            for j = i, #queue do
                remaining[#remaining + 1] = queue[j]
            end
            break
        elseif isRetryableFailure(status, op_err) then
            for j = i, #queue do
                remaining[#remaining + 1] = queue[j]
            end
            break
        else
            dropped = dropped + 1
            if op.type == "quote_create" then
                self:removeQuoteFromMap(op.digest, op.quote_key, op.feed_id)
            end
        end
    end

    local latest_queue = self.settings:outbox()
    if #latest_queue > initial_len then
        for j = initial_len + 1, #latest_queue do
            remaining[#remaining + 1] = latest_queue[j]
        end
    end

    self.settings:setOutbox(remaining)
    return { sent = sent, remaining = #remaining, dropped = dropped, auth_failed = auth_failed }
end

return Sync
