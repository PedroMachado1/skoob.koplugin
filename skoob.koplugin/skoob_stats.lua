local I18n = require("skoob_i18n")
local logger = require("logger")

local _ = I18n._
local T = I18n.T

local Stats = {}

local DB_NAME = "statistics.sqlite3"
local MIN_YEAR = 1950
local STEP_PAGES = 5
local CONFIRM_TURNS = 3
local MIN_TOLERANCE = 0.01
local MAX_TOLERANCE = 0.05
local MEANINGFUL_SECONDS = 30
local MEANINGFUL_PAGES = 2

local KOREADER_STATUS_MAP = {
    complete = "read",
    reading = "reading",
    abandoned = "abandoned",
}

local function clamp(value, min_val, max_val)
    if value < min_val then
        return min_val
    end
    if value > max_val then
        return max_val
    end
    return value
end

function Stats.isLeapYear(year)
    local y = tonumber(year)
    if y == nil then
        return false
    end
    return (y % 4 == 0 and y % 100 ~= 0) or (y % 400 == 0)
end

function Stats.daysInMonth(year, month)
    local m = tonumber(month)
    if m == 2 then
        return Stats.isLeapYear(year) and 29 or 28
    elseif m == 4 or m == 6 or m == 9 or m == 11 then
        return 30
    end
    return 31
end

local function formatYmd(y, m, d)
    return string.format("%04d-%02d-%02d", y, m, d)
end

local function shiftCivilDay(y, m, d, delta)
    local nd = d + delta
    local nm = m
    local ny = y
    while nd < 1 do
        nm = nm - 1
        if nm < 1 then
            nm = 12
            ny = ny - 1
        end
        nd = nd + Stats.daysInMonth(ny, nm)
    end
    while nd > Stats.daysInMonth(ny, nm) do
        nd = nd - Stats.daysInMonth(ny, nm)
        nm = nm + 1
        if nm > 12 then
            nm = 1
            ny = ny + 1
        end
    end
    return ny, nm, nd
end

function Stats.isValidYmd(ymd, min_year)
    if type(ymd) ~= "string" then
        return false
    end
    local ys, ms, ds = ymd:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if ys == nil then
        return false
    end
    local y = tonumber(ys)
    local m = tonumber(ms)
    local d = tonumber(ds)
    local floor_year = tonumber(min_year) or MIN_YEAR
    if y == nil or m == nil or d == nil then
        return false
    end
    if y < floor_year or m < 1 or m > 12 or d < 1 then
        return false
    end
    return d <= Stats.daysInMonth(y, m)
end

function Stats.parseDate(raw, opts)
    if type(raw) ~= "string" then
        return nil
    end
    opts = type(opts) == "table" and opts or {}
    local min_year = tonumber(opts.min_year) or MIN_YEAR
    local max_date = opts.max_date
    local trimmed = (raw:gsub("^%s+", ""):gsub("%s+$", ""))
    if trimmed == "" then
        return nil
    end

    local y, m, d

    -- DD/MM/YYYY
    local ds_br, ms_br, ys_br = trimmed:match("^(%d%d)/(%d%d)/(%d%d%d%d)$")
    if ys_br ~= nil then
        y, m, d = tonumber(ys_br), tonumber(ms_br), tonumber(ds_br)
    end

    -- YYYY-MM-DD
    if y == nil then
        local ys_iso, ms_iso, ds_iso = trimmed:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
        if ys_iso ~= nil then
            y, m, d = tonumber(ys_iso), tonumber(ms_iso), tonumber(ds_iso)
        end
    end

    -- ISO-8601 datetime converted to UTC civil date without os.time
    if y == nil then
        local ys, ms, ds, hh_s, mm_s, _ss, rest = trimmed:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)[T ](%d%d):(%d%d):(%d%d)(.*)$")
        if ys ~= nil then
            y, m, d = tonumber(ys), tonumber(ms), tonumber(ds)
            local hh = tonumber(hh_s)
            local mm = tonumber(mm_s)
            if y == nil or m == nil or d == nil or hh == nil or mm == nil
                or m < 1 or m > 12 or d < 1 or d > Stats.daysInMonth(y, m)
                or hh < 0 or hh > 23 or mm < 0 or mm > 59 then
                return nil
            end
            local tz_part = (rest or ""):gsub("^%.%d+", "")
            local tz_offset_min = 0
            if tz_part ~= "" and tz_part ~= "Z" and tz_part ~= "z" then
                local sign, tzh_s, tzm_s = tz_part:match("^([+-])(%d%d):?(%d%d)$")
                if sign ~= nil then
                    local tzh = tonumber(tzh_s) or 0
                    local tzm = tonumber(tzm_s) or 0
                    tz_offset_min = tzh * 60 + tzm
                    if sign == "-" then
                        tz_offset_min = -tz_offset_min
                    end
                end
            end
            local total_min = hh * 60 + mm - tz_offset_min
            if total_min < 0 then
                local day_shift = math.floor(total_min / 1440)
                y, m, d = shiftCivilDay(y, m, d, day_shift)
            elseif total_min >= 1440 then
                local day_shift = math.floor(total_min / 1440)
                y, m, d = shiftCivilDay(y, m, d, day_shift)
            end
        end
    end

    if y == nil or m == nil or d == nil then
        return nil
    end

    local ymd = formatYmd(y, m, d)
    if not Stats.isValidYmd(ymd, min_year) then
        return nil
    end
    if type(max_date) == "string" and max_date ~= "" and ymd > max_date then
        return nil
    end
    return ymd
end

function Stats.toSkoobIso(ymd)
    if not Stats.isValidYmd(ymd) then
        return nil
    end
    return ymd .. "T00:00:00.000-03:00"
end

function Stats.formatDisplay(ymd)
    local parsed = Stats.isValidYmd(ymd) and ymd or Stats.parseDate(ymd)
    if parsed == nil then
        return nil
    end
    local ys, ms, ds = parsed:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
    if ys == nil then
        return nil
    end
    return ds .. "/" .. ms .. "/" .. ys
end

function Stats.formatRange(started_at, finished_at, _labels)
    local s = Stats.parseDate(started_at)
    local f = Stats.parseDate(finished_at)
    local s_br = s and Stats.formatDisplay(s) or nil
    local f_br = f and Stats.formatDisplay(f) or nil
    if s_br and f_br then
        return s_br .. " – " .. f_br
    elseif s_br then
        return T(_("Started: %1"), s_br)
    elseif f_br then
        return T(_("Finished: %1"), f_br)
    end
    return nil
end

function Stats.readDocSummary(doc_settings)
    if doc_settings == nil or type(doc_settings.readSetting) ~= "function" then
        return {}
    end
    local ok, summary = pcall(function()
        return doc_settings:readSetting("summary")
    end)
    if not ok or type(summary) ~= "table" then
        return {}
    end
    local raw_status = type(summary.status) == "string" and summary.status or nil
    local skoob_status = raw_status and KOREADER_STATUS_MAP[raw_status] or nil
    local modified = Stats.parseDate(summary.modified)
    local rating_num = tonumber(summary.rating)
    local rating = nil
    if rating_num ~= nil then
        local r = math.floor(rating_num + 0.5)
        if r >= 1 and r <= 5 then
            rating = r
        end
    end
    return {
        raw_status = raw_status,
        skoob_status = skoob_status,
        modified = modified,
        rating = rating,
    }
end

function Stats.isBookFinished(doc_summary, percent)
    if type(doc_summary) == "table" and doc_summary.skoob_status == "read" then
        return true
    end
    if type(percent) == "number" and percent >= 0.99 then
        return true
    end
    return false
end

function Stats.defaultDbPath()
    local ok, DataStorage = pcall(require, "datastorage")
    if not ok or type(DataStorage) ~= "table" or type(DataStorage.getSettingsDir) ~= "function" then
        return nil
    end
    return DataStorage:getSettingsDir() .. "/" .. DB_NAME
end

local function sqlQuote(text)
    return "'" .. tostring(text or ""):gsub("'", "''") .. "'"
end

local function openSqliteReadOnly(db_path, sqlite_open)
    if type(db_path) ~= "string" or db_path == "" then
        return nil
    end
    if type(sqlite_open) == "function" then
        local ok, conn = pcall(sqlite_open, db_path, "ro")
        if ok and conn ~= nil then
            return conn
        end
        return nil
    end
    local ok_sq, SQ3 = pcall(require, "lua-ljsqlite3/init")
    if not ok_sq or type(SQ3) ~= "table" or type(SQ3.open) ~= "function" then
        return nil
    end
    local ok, conn = pcall(SQ3.open, db_path, "ro")
    if ok and conn ~= nil then
        return conn
    end
    return nil
end

local function queryBookIds(conn, digest)
    local q = sqlQuote(digest)
    local sql = string.format([[
        SELECT id FROM book
        WHERE md5 = %s
           OR (title != '' AND authors != '' AND (title, authors) IN (
               SELECT title, authors FROM book WHERE md5 = %s
           ));
    ]], q, q)
    local columns = conn:exec(sql)
    if columns == nil or type(columns[1]) ~= "table" or #columns[1] == 0 then
        return nil
    end
    local ids = {}
    for i = 1, #columns[1] do
        local id = tonumber(columns[1][i])
        if id ~= nil then
            ids[#ids + 1] = tostring(math.floor(id))
        end
    end
    if #ids == 0 then
        return nil
    end
    return table.concat(ids, ",")
end

local function queryDays(conn, book_ids, exclude_after_ts)
    local time_filter = "start_time > 0"
    if type(exclude_after_ts) == "number" and exclude_after_ts > 0 then
        time_filter = time_filter .. string.format(" AND start_time < %d", math.floor(exclude_after_ts))
    end
    local sql = string.format([[
        SELECT date(start_time, 'unixepoch', 'localtime') AS day,
               SUM(duration) AS seconds,
               COUNT(DISTINCT page) AS pages,
               MAX(CASE WHEN total_pages >= 1 THEN page * 1.0 / total_pages ELSE 0 END) AS max_frac
        FROM page_stat_data
        WHERE id_book IN (%s) AND %s
        GROUP BY day
        ORDER BY day ASC;
    ]], book_ids, time_filter)
    local columns = conn:exec(sql)
    if columns == nil or type(columns[1]) ~= "table" or #columns[1] == 0 then
        return {}
    end
    local days = {}
    for i = 1, #columns[1] do
        local day = Stats.parseDate(tostring(columns[1][i] or ""))
        if day ~= nil then
            days[#days + 1] = {
                day = day,
                seconds = tonumber(columns[2] and columns[2][i]) or 0,
                pages = tonumber(columns[3] and columns[3][i]) or 0,
                max_frac = tonumber(columns[4] and columns[4][i]) or 0,
            }
        end
    end
    return days
end

function Stats.extractReadingDates(digest, opts)
    opts = type(opts) == "table" and opts or {}
    local today = opts.today or os.date("%Y-%m-%d")
    local summary = opts.doc_summary
    if summary == nil then
        local ds = opts.doc_settings or (opts.ui and opts.ui.doc_settings)
        summary = Stats.readDocSummary(ds)
    end

    if opts.flush_stats ~= false and opts.ui and opts.ui.statistics and type(opts.ui.statistics.insertDB) == "function" then
        local ok_flush, err_flush = pcall(opts.ui.statistics.insertDB, opts.ui.statistics)
        if not ok_flush then
            logger.warn("Skoob: could not flush KOReader statistics:", tostring(err_flush))
        end
    end

    local days = {}
    if type(digest) == "string" and digest ~= "" then
        local db_path = opts.db_path or Stats.defaultDbPath()
        local conn = openSqliteReadOnly(db_path, opts.sqlite_open)
        if conn ~= nil then
            local ok, queried = pcall(function()
                local book_ids = queryBookIds(conn, digest)
                if book_ids == nil then
                    return {}
                end
                local rows = queryDays(conn, book_ids, opts.exclude_after_ts)
                if #rows == 0 and type(opts.exclude_after_ts) == "number" and opts.exclude_after_ts > 0 then
                    rows = queryDays(conn, book_ids, nil)
                end
                return rows
            end)
            pcall(function()
                if type(conn.close) == "function" then
                    conn:close()
                end
            end)
            if ok and type(queried) == "table" then
                days = queried
            elseif not ok then
                logger.warn("Skoob: could not read statistics.sqlite3:", tostring(queried))
            end
        end
    end

    if type(opts.since_date) == "string" and opts.since_date ~= "" then
        local filtered = {}
        local exclusive = opts.since_exclusive == true
        for _i, row in ipairs(days) do
            if (exclusive and row.day > opts.since_date) or (not exclusive and row.day >= opts.since_date) then
                filtered[#filtered + 1] = row
            end
        end
        days = filtered
    end

    local meaningful = {}
    for _i, row in ipairs(days) do
        if row.seconds >= MEANINGFUL_SECONDS or row.pages >= MEANINGFUL_PAGES then
            meaningful[#meaningful + 1] = row
        end
    end
    if #meaningful == 0 then
        meaningful = days
    end

    local started_at = meaningful[1] and meaningful[1].day or nil
    local finished_at = nil
    if opts.is_finished == true then
        local last_day = meaningful[#meaningful] and meaningful[#meaningful].day or nil
        local summary_mod = (type(summary) == "table" and summary.skoob_status == "read") and summary.modified or nil
        if summary_mod and last_day then
            if summary_mod == today and last_day < today then
                finished_at = last_day
            elseif started_at and summary_mod < started_at then
                finished_at = last_day
            else
                finished_at = summary_mod
            end
        else
            finished_at = summary_mod or last_day
        end
    end

    if started_at and finished_at and started_at > finished_at then
        started_at = finished_at
    end

    local source = "none"
    if #days > 0 then
        source = "statistics"
    elseif finished_at ~= nil then
        source = "summary"
    end

    return {
        started_at = started_at,
        finished_at = finished_at,
        source = source,
        days_count = #days,
    }
end

local PositionTracker = {}
PositionTracker.__index = PositionTracker

function PositionTracker:tolerance()
    local span = STEP_PAGES / (self.total_pages or 300)
    return clamp(span, MIN_TOLERANCE, MAX_TOLERANCE)
end

function PositionTracker:observe(percent)
    if type(percent) ~= "number" then
        return
    end
    local p = clamp(percent, 0, 1)
    if self.anchor == nil then
        self.anchor = p
        return
    end
    local tol = self:tolerance()
    if self.visit ~= nil then
        if math.abs(p - self.anchor) <= tol then
            self.visit = nil
            self.anchor = p
            return
        end
        local drift = p - self.visit.percent
        if drift > 0 and drift <= tol then
            self.visit.turns = self.visit.turns + 1
            self.visit.percent = p
            if self.visit.turns >= CONFIRM_TURNS then
                self.anchor = self.visit.percent
                self.visit = nil
            end
        elseif drift < 0 or drift > tol then
            self.visit = { percent = p, turns = 0 }
        end
        return
    end
    if math.abs(p - self.anchor) > tol then
        self.visit = { percent = p, turns = 0 }
        return
    end
    self.anchor = p
end

function PositionTracker:confirmedPercent()
    return self.anchor
end

function PositionTracker:hasPendingJump()
    return self.visit ~= nil
end

function PositionTracker:settle(percent)
    if type(percent) == "number" then
        self.anchor = clamp(percent, 0, 1)
    end
    self.visit = nil
end

function Stats.newPositionTracker(initial_percent, total_pages)
    local pages = tonumber(total_pages)
    local tracker = setmetatable({
        total_pages = (pages ~= nil and pages > 0) and pages or nil,
        anchor = nil,
        visit = nil,
    }, PositionTracker)
    if type(initial_percent) == "number" then
        tracker.anchor = clamp(initial_percent, 0, 1)
    end
    return tracker
end

return Stats
