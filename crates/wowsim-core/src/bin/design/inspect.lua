local function inspect()
    local res = {
        tab = nil,
        owner_kind = nil,
        place_id = nil,
        nav_depth = 0,
        chosen = nil,
        mouse_mode = (WC and WC.Mouse and WC.Mouse()) == true,
        legend_shown = false,
        item_count = 0,
        stop_count = 0,
        dual_press_hold = {},
        focusable_labels = {},
        lit_rows = 0,
        dash_unknowns = {},
        has_side_panel = false,
        side_panel_w = 0,
        side_panel_h = 0,
        side_panel_text_count = 0,
        side_panel_tex_count = 0,
        chips_shown = false,
        chip_count = 0,
        loading_bar_shown = false,
    }
    local win = WC and WC.Companion and WC.Companion.window and WC.Companion.window()
    if win then
        res.tab = win:GetAttribute("tab")
        if win.legend and win.legend.IsShown and win.legend:IsShown() then
            res.legend_shown = true
        end
    end

    local function countInk(frame)
        local texts, texs = 0, 0
        local seen = {}
        local function walk(f)
            if not f or seen[f] then return end
            seen[f] = true
            if f.IsShown and not f:IsShown() then return end
            if f:GetObjectType() == "FontString" then
                local t = f.GetText and f:GetText() or f.text
                if type(t) == "string" and t:match("%S") then
                    texts = texts + 1
                end
            elseif f:GetObjectType() == "Texture" then
                if f:GetTexture() or f:GetAtlas() then
                    texs = texs + 1
                end
            end
            for _, ch in ipairs({f:GetChildren()}) do walk(ch) end
            for _, ch in ipairs({f:GetRegions()}) do walk(ch) end
        end
        walk(frame)
        return texts, texs
    end

    local function scanItems(items, rows, chosen)
        if type(items) ~= "table" then return end
        res.item_count = #items
        for i, it in ipairs(items) do
            if type(it) == "table" then
                local isStop = WC.Row.IsStop(it)
                if isStop then
                    res.stop_count = res.stop_count + 1
                end
                if (it.label or it.heading) and not it.kind and isStop then
                    res.focusable_labels[#res.focusable_labels + 1] = {
                        index = i, ident = tostring(it.ident or it.key or i), name = tostring(it.label or it.name or ""),
                    }
                end
                local hasNav = (it.go ~= nil) or (it.dest ~= nil) or (it.kind == "door")
                local hasHold = (type(it.press) == "table" and it.press.hold ~= nil and it.press.hold ~= false)
                    or (type(it.action) == "table" and it.action.hold ~= nil and it.action.hold ~= false)
                local hasImmediatePress = type(it.press) == "table" and (it.press.fn ~= nil or it.press.macro ~= nil) and not it.press.hold
                if hasHold and (hasNav or hasImmediatePress) then
                    res.dual_press_hold[#res.dual_press_hold + 1] = {
                        index = i,
                        ident = tostring(it.ident or it.key or i),
                        name = tostring(it.name or ""),
                        kind = tostring(it.kind or ""),
                        hasNav = hasNav,
                        hasHold = hasHold,
                    }
                end
                if type(it.cells) == "table" then
                    for ci, cv in ipairs(it.cells) do
                        local txt = type(cv) == "table" and cv.text or cv
                        if txt == "-" or txt == "--" or txt == "N/A" then
                            res.dash_unknowns[#res.dash_unknowns + 1] = {
                                index = i, cell = ci, ident = tostring(it.ident or it.key or i), text = tostring(txt),
                            }
                        end
                    end
                end
                if it.kind == "door" or it.go ~= nil or it.dest ~= nil then
                    if it == chosen then res.chosen_door = not WC.Row.IsDim(it) end
                end
            end
        end
        for _, row in ipairs(rows) do
            if row:IsVisible() and (row.chosen or (row.lit and row.lit:IsShown())) then
                res.lit_rows = res.lit_rows + 1
            end
        end
    end

    local W = WowCompanionCompendium
    local book = W.BookUI
    local activeOwner, det
    if book.page and book.page:IsVisible() then
        local rows = W.BookList
        activeOwner, det = book, W.BookPreview.frame()
        res.owner_kind = book.name
        res.nav_depth = W.BookNav:Depth()
        res.chosen = rows.ident(rows.selected())
        scanItems(rows.items(), rows.pool(), rows.selectedItem())
    else
        for name, owner in pairs(WC.Kept("RowOwners")) do
            local page = owner.page
            if name ~= "Panel" and page and page.scroll and page.scroll:IsVisible() then
                activeOwner, det = owner, page.detail
                res.owner_kind = name
                res.chosen = owner.chosen
                res.nav_depth = owner.nav:Depth()
                scanItems(owner.items, owner.list.rows, owner:Chosen())
                break
            end
        end
    end
    if activeOwner then
        local top = activeOwner:Top()
        local place = top and (top.place or top)
        res.place_id = place and (place.id or place.kind)
        if det and det:IsVisible() then
            res.has_side_panel = true
            res.side_panel_w = det:GetWidth() or 0
            res.side_panel_h = det:GetHeight() or 0
            res.side_panel_text_count, res.side_panel_tex_count = countInk(det)
        end
        if activeOwner.chips and activeOwner.chips:IsVisible() then
            res.chips_shown = true
        end
        if activeOwner.header and activeOwner.header.progress and activeOwner.header.progress:IsVisible() then
            res.loading_bar_shown = true
        end
    end

    return res
end
return inspect()
