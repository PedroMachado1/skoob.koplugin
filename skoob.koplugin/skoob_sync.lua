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

local function isRetryableFailure(status)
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

function Sync:queueOp(op)
    local queue = self.settings:outbox()
    local next_queue = {}

    for _i, existing in ipairs(queue) do
        local same_target = existing.type == op.type and tostring(existing.edition_id) == tostring(op.edition_id)
        local should_replace = same_target
            and not (op.type == "progress" and op.text ~= nil and op.text ~= "")
            and not (existing.type == "progress" and existing.text ~= nil and existing.text ~= "")
        if not should_replace then
            next_queue[#next_queue + 1] = existing
        end
    end

    next_queue[#next_queue + 1] = op

    while #next_queue > MAX_OUTBOX_ITEMS do
        table.remove(next_queue, 1)
    end

    self.settings:setOutbox(next_queue)
end

function Sync:recordProgressSynced(digest, progress_type, progress_value, history_id, is_comment)
    local link = self.settings:getLink(digest)
    if link == nil then
        return
    end
    link.last_progress_type = progress_type
    link.last_progress_value = progress_value
    link.synced_at = self.now()
    if not is_comment and history_id ~= nil and history_id ~= "" then
        link.history_entry = {
            id = tostring(history_id),
            date = self:today(),
        }
    end
    self.settings:setLink(digest, link)
end

function Sync:recordStatusSynced(digest, status)
    local link = self.settings:getLink(digest)
    if link == nil then
        return
    end
    link.status = status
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
            return false
        end
        local st_data = self.api:setBookStatus(op.edition_id, "reading", timeout, api_options)
        if st_data ~= nil then
            self:recordStatusSynced(digest, "reading")
            local refreshed = self.settings:getLink(digest)
            if type(refreshed) == "table" then
                link = refreshed
            end
            link.status = "reading"
            moved_to_reading = true
            return true
        end
        return false
    end

    if link.status == "want_to_read" then
        promoteToReading()
    end

    local data, status, err, history_id, updated = self:sendProgressSmart(
        digest,
        link,
        op,
        timeout,
        api_options
    )

    if data == nil and status == 404 and not moved_to_reading then
        if promoteToReading() then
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

function Sync:pushProgress(digest, percent, opts)
    opts = opts or {}
    local link = self.settings:getLink(digest)
    if link == nil or link.edition_id == nil then
        return { state = "unlinked" }
    end

    local mode = opts.mode or self.settings:progressMode()
    local progress_type, progress_value = Sync.computeProgress(mode, percent, link.pages)
    local clean_text = trim(opts.text)
    local has_comment = clean_text ~= ""

    if not opts.force and not has_comment
        and link.last_progress_type == progress_type
        and link.last_progress_value == progress_value then
        return { state = "unchanged", progress_type = progress_type, progress_value = progress_value }
    end

    local op = {
        type = "progress",
        digest = digest,
        edition_id = link.edition_id,
        progress_type = progress_type,
        progress_value = progress_value,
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
        self:recordProgressSynced(digest, progress_type, progress_value, history_id, has_comment)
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

    if isRetryableFailure(status) then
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

    if isRetryableFailure(status) then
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

    if isRetryableFailure(status) then
        self:queueOp(op)
        return { state = "queued", status = status, err = err, rating = num }
    end

    return { state = "rejected", status = status, err = err }
end

function Sync:flushOutbox(opts)
    opts = opts or {}
    local queue = self.settings:outbox()
    if #queue == 0 then
        return { sent = 0, remaining = 0, dropped = 0, auth_failed = false }
    end

    local sent = 0
    local dropped = 0
    local auth_failed = false
    local remaining = {}

    for i, op in ipairs(queue) do
        local data, status
        if op.type == "progress" then
            local link = self.settings:getLink(op.digest) or { edition_id = op.edition_id }
            local has_comment = op.text ~= nil and op.text ~= ""
            local _err, history_id
            data, status, _err, history_id = self:sendProgressWithAutoReading(op.digest, link, op, opts.timeout)
            if data ~= nil then
                self:recordProgressSynced(op.digest, op.progress_type, op.progress_value, history_id, has_comment)
            end
        elseif op.type == "status" then
            data, status = self.api:setBookStatus(op.edition_id, op.status, opts.timeout)
            if data ~= nil then
                self:recordStatusSynced(op.digest, op.status)
            end
        elseif op.type == "rating" then
            data, status = self.api:setBookRating(op.edition_id, op.rating, opts.timeout)
            if data ~= nil then
                self:recordRatingSynced(op.digest, op.rating)
            end
        else
            dropped = dropped + 1
            data = true
        end

        if data ~= nil then
            if op.type == "progress" or op.type == "status" or op.type == "rating" then
                sent = sent + 1
            end
        elseif isAuthFailure(status) then
            auth_failed = true
            for j = i, #queue do
                remaining[#remaining + 1] = queue[j]
            end
            break
        elseif isRetryableFailure(status) then
            for j = i, #queue do
                remaining[#remaining + 1] = queue[j]
            end
            break
        else
            dropped = dropped + 1
        end
    end

    self.settings:setOutbox(remaining)
    return { sent = sent, remaining = #remaining, dropped = dropped, auth_failed = auth_failed }
end

return Sync
