local Canvas = require("skoob_canvas")
local Theme = require("skoob_theme")

local Scroll = {}

function Scroll.snap(value, step, max_scroll)
    max_scroll = math.max(0, math.floor(max_scroll or 0))
    local v = tonumber(value) or 0
    if step and step > 0 then
        v = math.floor(v / step + 0.5) * step
    end
    return math.max(0, math.min(math.floor(v), max_scroll))
end

function Scroll.setBounds(view, x, y, w, h, step)
    if not view then
        return
    end
    view.list_bounds = {
        x = math.floor(x),
        y = math.floor(y),
        w = math.floor(w),
        h = math.floor(h),
    }
    view.scroll_step = step
end

function Scroll.compute(total_h, viewport_h, step)
    local max_scroll = math.max(0, math.floor(total_h - viewport_h))
    if max_scroll > 0 and step and step > 0 then
        max_scroll = math.ceil(max_scroll / step) * step
    end
    local page_step = viewport_h
    if step and step > 0 then
        local rows = math.max(1, math.floor(viewport_h / step))
        page_step = rows * step
    end
    return {
        max_scroll = max_scroll,
        page_step = page_step,
    }
end

function Scroll.list(view, bb, items, x, y, w, h, scroll, item_h, gap, draw_fn, opts)
    opts = opts or {}
    local list = items or {}
    local step = item_h + gap
    Scroll.setBounds(view, x, y, w, h, step)

    local total_h = 0
    if #list > 0 then
        total_h = #list * item_h + (#list - 1) * gap + (opts.footer_h or 0)
    end
    local info = Scroll.compute(total_h, h, step)
    if view then
        view.scroll_page_step = info.page_step
    end

    local cur_scroll = Scroll.snap(scroll or 0, step, info.max_scroll)
    local scrollable = info.max_scroll > 0
    local cy = y - cur_scroll
    local count = #list
    for idx = 1, count do
        if cy + item_h > y and cy < y + h then
            draw_fn(list[idx], cy, scrollable, idx, count)
        end
        cy = cy + step
    end
    return info.max_scroll, cur_scroll
end

function Scroll.grid(view, bb, items, x, y, w, h, scroll, cols, cell_h, gap, draw_fn, opts)
    opts = opts or {}
    local list = items or {}
    cols = math.max(1, cols or 3)
    local rows = math.ceil(#list / cols)
    local step = cell_h + gap
    Scroll.setBounds(view, x, y, w, h, step)

    local total_h = 0
    if rows > 0 then
        total_h = rows * cell_h + (rows - 1) * gap + (opts.footer_h or 0)
    end
    local info = Scroll.compute(total_h, h, step)
    if view then
        view.scroll_page_step = info.page_step
    end

    local cur_scroll = Scroll.snap(scroll or 0, step, info.max_scroll)
    local scrollable = info.max_scroll > 0
    local cell_w = math.floor((w - gap * (cols - 1)) / cols)

    for r = 0, rows - 1 do
        local ry = y + r * step - cur_scroll
        if ry + cell_h > y and ry < y + h then
            for c = 0, cols - 1 do
                local idx = r * cols + c + 1
                if idx <= #list then
                    local cx = x + c * (cell_w + gap)
                    draw_fn(list[idx], cx, ry, cell_w, cell_h, scrollable, idx, #list)
                end
            end
        end
    end
    return info.max_scroll, cur_scroll
end

function Scroll.drawScrollbar(view, bb, max_scroll, scroll, pal)
    if not view or not view.list_bounds or not max_scroll or max_scroll <= 0 then
        if view then
            view.scrollbar = nil
        end
        return
    end
    pal = pal or Theme.palette()
    local b = view.list_bounds
    local margin = Theme.s(6)
    local track_w = math.max(1, Theme.s(1))
    local thumb_w = math.max(track_w + 2, Theme.s(6))
    local touch_w = math.max(Theme.s(30), 28)
    local thumb_x = b.x + b.w - margin - thumb_w
    local track_x = thumb_x + math.floor((thumb_w - track_w) / 2)
    local track_y = b.y + margin
    local track_h = b.h - margin * 2
    if track_h <= Theme.s(24) then
        view.scrollbar = nil
        return
    end

    local clamped = math.max(0, math.min(scroll or 0, max_scroll))
    local total_h = max_scroll + b.h
    local thumb_h = math.max(Theme.s(28), math.floor(track_h * b.h / total_h))
    thumb_h = math.min(track_h, thumb_h)
    local travel = track_h - thumb_h
    local thumb_y = track_y
    if travel > 0 then
        thumb_y = track_y + math.floor(travel * clamped / max_scroll)
    end

    Canvas.roundedRect(bb, track_x, track_y, track_w, track_h, pal.muted, math.floor(track_w / 2))
    Canvas.roundedRect(bb, thumb_x, thumb_y, thumb_w, thumb_h, pal.ink, math.floor(thumb_w / 2))

    view.scrollbar = {
        zone = { x = thumb_x - touch_w + thumb_w, y = b.y, w = touch_w, h = b.h },
        track_x = track_x,
        track_y = track_y,
        track_w = track_w,
        track_h = track_h,
        thumb_x = thumb_x,
        thumb_w = thumb_w,
        thumb_h = thumb_h,
        travel = travel,
        max_scroll = max_scroll,
        step = view.scroll_step,
        region = { x = b.x, y = b.y, w = b.w, h = b.h },
        _thumb_y = thumb_y,
    }
end

function Scroll.hitScrollbar(view, px, py)
    local sb = view and view.scrollbar
    if not sb or not sb.zone or not px or not py then
        return false
    end
    local z = sb.zone
    return px >= z.x and px < z.x + z.w and py >= z.y and py < z.y + z.h
end

function Scroll.applyY(view, pos_y, cur_scroll)
    local sb = view and view.scrollbar
    if not sb or sb.travel <= 0 then
        return false, cur_scroll or 0
    end
    local ratio = (pos_y - sb.track_y - math.floor(sb.thumb_h / 2)) / sb.travel
    ratio = math.max(0, math.min(1, ratio))
    local next_scroll
    if ratio <= 0 then
        next_scroll = 0
    elseif ratio >= 1 then
        next_scroll = sb.max_scroll
    else
        next_scroll = Scroll.snap(sb.max_scroll * ratio, sb.step, sb.max_scroll)
    end
    if next_scroll == (cur_scroll or 0) then
        return false, next_scroll
    end
    return true, next_scroll
end

function Scroll.paintDragThumb(view, bb, pos_y, pal)
    local sb = view and view.scrollbar
    if not sb or sb.travel <= 0 or not bb then
        return nil
    end
    pal = pal or Theme.palette()
    local thumb_y = math.max(sb.track_y, math.min(sb.track_y + sb.travel, pos_y - math.floor(sb.thumb_h / 2)))
    local prev_y = sb._thumb_y
    if prev_y == thumb_y then
        return nil
    end
    local pad = 1
    local function thumbRect(ty)
        local top = math.max(sb.track_y, ty - pad)
        local bottom = math.min(sb.track_y + sb.track_h, ty + sb.thumb_h + pad)
        return { x = sb.thumb_x, y = top, w = sb.thumb_w, h = bottom - top }
    end

    local rects = { thumbRect(thumb_y) }
    if prev_y then
        rects[#rects + 1] = thumbRect(prev_y)
    end
    for _i, rect in ipairs(rects) do
        Canvas.rect(bb, rect.x, rect.y, rect.w, rect.h, pal.bg)
    end
    Canvas.roundedRect(bb, sb.track_x, sb.track_y, sb.track_w, sb.track_h, pal.muted, math.floor(sb.track_w / 2))
    Canvas.roundedRect(bb, sb.thumb_x, thumb_y, sb.thumb_w, sb.thumb_h, pal.ink, math.floor(sb.thumb_w / 2))
    sb._thumb_y = thumb_y
    return rects
end

return Scroll
