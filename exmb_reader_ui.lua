local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local RenderText = require("ui/rendertext")
local Screen = Device.screen
local UIManager = require("ui/uimanager")
local Widget = require("ui/widget/widget")
local util = require("util")

local EXMBTheme = require("exmb_theme")

local ReaderUI_PSP = {}

------------------------------------------------------------------------
-- Mapeo de iconos de pestañas de KOReader / CREngine / Kopt / Meguru
-- hacia nuestros iconos Studio PNG prerenderizados
------------------------------------------------------------------------
local function mapConfigTabIcon(icon_str, idx, total)
    local s = tostring(icon_str or ""):lower()
    if s:find("reading") then return "cat_reading", "Lectura" end
    if s:find("rotat") then return "ic_rotate", "Rotación" end
    if s:find("crop") then return "ic_crop", "Recorte" end
    if s:find("page") or s:find("margin") or s:find("size") and s:find("page") then return "ic_margin", "Página" end
    if s:find("view") or s:find("column") or s:find("typeset") then return "ic_view", "Vista" end
    if s:find("text") or s:find("font") then return "ic_font", "Tipografía" end
    if s:find("contrast") or s:find("tone") or s:find("gamma") or s:find("light") then return "ic_tone", "Tono" end
    if s:find("info") then return "ic_info", "Información" end
    if s:find("setting") or s:find("gear") then return "sub_setting", "Ajustes" end
    if s:find("search") or s:find("ocr") then return "ic_search", "Búsqueda" end
    -- Fallback inteligente por posición
    local fallback = { "cat_reading", "ic_margin", "ic_rotate", "ic_tone", "ic_info", "ic_font", "sub_setting" }
    local names    = { "Lectura", "Página", "Rotar", "Tono", "Info", "Texto", "Ajustes" }
    local fi = ((idx - 1) % #fallback) + 1
    return fallback[fi], names[fi]
end

local function countTabEntries(tab)
    if type(tab) ~= "table" then return 0 end
    local n = 0
    for _, entry in ipairs(tab) do
        if type(entry) == "table" then
            local title = nil
            if type(entry.text_func) == "function" then
                local ok_t, val = pcall(entry.text_func)
                if ok_t then title = val end
            else
                title = entry.text
            end
            if title and title ~= "" and title ~= "KOMenu:separator" then
                n = n + 1
            end
        end
    end
    return n
end

local TOP_ICON_FALLBACKS = { "ic_view", "cat_collections", "ic_info", "ic_tone", "sub_folder", "cat_reading", "ic_margin", "ic_crop" }

local function isCanonicalTopTab(tab)
    local id = tostring(tab and tab.id or ""):lower()
    return id == "navi" or id == "typeset" or id == "setting" or id == "tools"
        or id == "search" or id == "filemanager" or id == "main"
end

local function resolveTopTabIcon(tab, is_action)
    local id = tostring(tab and tab.id or ""):lower()
    local s  = tostring(tab and tab.icon or ""):lower()

    if id == "navi" or s:find("navi", 1, true) or s:find("toc", 1, true) then
        return "ic_toc", "Navegación"
    end
    if id == "typeset" or s:find("typeset", 1, true) or s:find("text", 1, true) or s:find("font", 1, true) then
        return "ic_font", "Texto"
    end
    if id == "setting" or (not is_action and (s:find("setting", 1, true) or s:find("gear", 1, true))) then
        return "sub_setting", "Ajustes"
    end
    if id == "tools" or s:find("tool", 1, true) then
        return "cat_settings", "Herramientas"
    end
    if id == "search" or s:find("search", 1, true) then
        return "ic_search", "Buscar"
    end
    if id == "filemanager" or s:find("file", 1, true) or s:find("browser", 1, true) then
        return "cat_library", "Biblioteca"
    end
    if id == "main" or s:find("menu", 1, true) or s:find("more", 1, true) then
        return "ic_more", "Sistema"
    end
    if s:find("crop", 1, true) then return "ic_crop", "Recorte" end
    if s:find("rotat", 1, true) then return "ic_rotate", "Rotación" end
    if s:find("contrast", 1, true) or s:find("tone", 1, true) or s:find("light", 1, true) or s:find("bright", 1, true) then
        return "ic_tone", "Pantalla"
    end
    if s:find("page", 1, true) or s:find("margin", 1, true) then return "ic_margin", "Página" end
    if s:find("view", 1, true) or s:find("layout", 1, true) then return "ic_view", "Vista" end
    if s:find("plus", 1, true) or s:find("home", 1, true) or s:find("star", 1, true) or s:find("fav", 1, true) then
        return "cat_collections", "Accesos"
    end

    local custom_lbl = (tab and type(tab.text) == "string" and tab.text ~= "" and tab.text)
        or (is_action and "Atajo" or "Extra")
    return is_action and "ic_view" or "ic_info", custom_lbl
end

local function getDocHeaderInfo(ui)
    local title = "Leyendo"
    local cur_p, tot_p = 1, 1
    if ui and ui.document then
        local fp = ui.document.file or ""
        local _, fn = util.splitFilePathName(fp)
        title = (fn and fn:gsub("%.[^%.]+$", "")) or title
        local ok_p, props = pcall(ui.document.getProps, ui.document)
        if ok_p and type(props) == "table" and props.title and props.title ~= "" then
            title = props.title
        end
        if ui.document.getPageCount then
            local ok_t, pc = pcall(ui.document.getPageCount, ui.document)
            if ok_t and pc and pc > 0 then tot_p = pc end
        end
        if ui.view and ui.view.state and ui.view.state.page then
            cur_p = ui.view.state.page
        elseif ui.document.getCurrentPage then
            local ok_c, cp = pcall(ui.document.getCurrentPage, ui.document)
            if ok_c and cp then cur_p = cp end
        end
    end
    local ratio = (tot_p > 0) and math.max(0, math.min(1, cur_p / tot_p)) or 0
    return title, cur_p, tot_p, ratio
end

------------------------------------------------------------------------
-- 1. PSPConfigDialog: Panel Inferior Translúcido PSP para EPUB, PDF y MEGURU
-- Compatible 100% con CreOptions, KoptOptions y los 5 tabs curados de Meguru!
------------------------------------------------------------------------
local PSPConfigDialog = InputContainer:extend{
    plugin_path = nil,
    ui = nil,
    document = nil,
    configurable = nil,
    config_options = nil,
    panel_index = 1,
    close_callback = nil,
    onOpenNative = nil,
    is_always_active = true,
    covers_footer = true,
}

function PSPConfigDialog:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.dialog_frame = { dimen = self.dimen }
    self.theme = self.theme or EXMBTheme:new(self.plugin_path) -- ReaderConfig repite init() al cambiar de tamaño
    self.panel_index = self.panel_index or 1
    self.row_scroll = 0
    self.hits = {}
    -- Con un dedo aún en la pantalla, el panel se ha abierto a mitad de un gesto que falta por terminar
    local detector = Device.input.gesture_detector
    self.opened_by_pan = detector and detector.active_contacts and next(detector.active_contacts) ~= nil

    self.ges_events = {
        Tap   = { GestureRange:new{ ges = "tap",   range = self.dimen } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
        Hold  = { GestureRange:new{ ges = "hold",  range = self.dimen } },
    }
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
    end
end

function PSPConfigDialog:onClose()
    UIManager:close(self)
    return true
end

-- KOReader abre los dos menús del lector a la vez: el superior manda en la franja de título
function PSPConfigDialog:getTopMenu()
    return self.ui and self.ui.menu and self.ui.menu.menu_container
end

-- La zona se calcula tras pintar: el alto del panel cambia con el número de filas de cada pestaña
function PSPConfigDialog:refreshMenuRegion(flash)
    local old_y = self.scrim_y
    UIManager:setDirty("all", function()
        -- Entera al abrir (franja del título) y con el menú superior abierto (su borde se mueve con el nuestro)
        local top_y = (not old_y or self:getTopMenu()) and 0
            or math.max(0, math.min(old_y, self.scrim_y or 0) - Screen:scaleBySize(16))
        return flash and "flashui" or "ui", Geom:new{ x = 0, y = top_y, w = self.dimen.w, h = self.dimen.h - top_y }
    end)
end

function PSPConfigDialog:onShowConfigPanel(index)
    local total = self.config_options and #self.config_options or 1
    self.panel_index = math.max(1, math.min(index or 1, total))
    self.row_scroll = 0
    self:refreshMenuRegion(true)
    return true
end

function PSPConfigDialog:update()
    self:refreshMenuRegion(true)
end

-- El de KOReader. Meguru lo sustituye en cada panel para guardarlo en sus propios ajustes.
PSPConfigDialog.onMakeDefault = require("ui/widget/configdialog").onMakeDefault

function PSPConfigDialog:closeDialog()
    UIManager:close(self)
end

function PSPConfigDialog:onCloseWidget()
    if self.theme then self.theme:free() end
    if self.close_callback then
        pcall(self.close_callback)
    end
    UIManager:setDirty("all", "flashui")
end

function PSPConfigDialog:getOptionCurrentValue(opt)
    if type(opt.current_func) == "function" then
        local ok, v = pcall(opt.current_func, self.configurable)
        if ok and v ~= nil then return v end
    end
    if self.configurable and opt.name and self.configurable[opt.name] ~= nil then
        return self.configurable[opt.name]
    end
    return opt.default_value
end

function PSPConfigDialog:findSelectedPos(opt, choices_len)
    local cur = self:getOptionCurrentValue(opt)
    if cur == nil then return 0 end -- botones de acción (reducir/aumentar): no hay nada seleccionado
    local vals = opt.values or opt.args
    local best, best_diff = 1, math.huge
    if type(vals) == "table" then
        for i, v in ipairs(vals) do
            if v == cur then return i end
            if type(v) == "number" and type(cur) == "number" then
                -- Valor ajustado fuera de la lista: el más cercano, como el panel nativo
                local diff = math.abs(v - cur)
                if diff < best_diff then best, best_diff = i, diff end
            elseif type(v) == "table" and type(cur) == "table" and util.tableEquals(v, cur) then
                return i -- p. ej. márgenes {izquierdo, derecho}
            end
        end
    end
    return best
end

function PSPConfigDialog:applyOptionChoice(opt, pos)
    if not opt or not self.ui then return end
    local vals = opt.values
    local args = opt.args
    local ev   = opt.event
    local nm   = opt.name

    UIManager:nextTick(function()
        if type(vals) == "table" and nm and vals[pos] ~= nil then
            self.ui:handleEvent(Event:new("ConfigChange", nm, vals[pos]))
        end
        if ev then
            local arg = (type(args) == "table") and args[pos] or (type(vals) == "table" and vals[pos] or nil)
            self.ui:handleEvent(Event:new(ev, arg))
        end
        UIManager:setDirty("all", "flashui")
    end)
end

function PSPConfigDialog:getVisibleRows()
    local panel = self.config_options and self.config_options[self.panel_index]
    if not panel or type(panel.options) ~= "table" then return {} end
    local rows = {}
    for _, opt in ipairs(panel.options) do
        if type(opt) == "table" then
            local show = opt.show ~= false
            if type(opt.show_func) == "function" then
                local ok_s, res = pcall(opt.show_func, self.configurable, self.document)
                show = not ok_s or res and true or false
            end
            if show and (opt.name_text or opt.name_text_func or opt.name) then
                local enabled = true
                if type(opt.enabled_func) == "function" then
                    local ok_e, res = pcall(opt.enabled_func, self.configurable, self.document)
                    if ok_e and not res then enabled = false end
                end
                local labels = opt.toggle or opt.labels
                local vals = opt.values or opt.args
                if (type(labels) == "table" and #labels > 0) or (type(vals) == "table" and #vals > 0) then
                    table.insert(rows, { opt = opt, enabled = enabled, labels = labels, vals = vals })
                end
            end
        end
    end
    return rows
end

-- Los márgenes izq/dcha son tablas {15, 15}
-- Primera fuente con la que cabe el texto (la última si ninguna)
local function fitFace(faces, text, max_w)
    for _, face in ipairs(faces) do
        if RenderText:sizeUtf8Text(0, math.huge, face, text, true).x <= max_w then return face end
    end
    return faces[#faces]
end

-- Reparte el ancho según lo que ocupa cada opción. Devuelve nil si no caben ni con letra pequeña.
local function layoutChoices(faces, texts, area_w, min_gap)
    for _, face in ipairs(faces) do
        local widths, total = {}, 0
        for i, text in ipairs(texts) do
            widths[i] = RenderText:sizeUtf8Text(0, math.huge, face, text, true).x
            total = total + widths[i]
        end
        local gap = math.floor((area_w - total) / #texts)
        if gap >= min_gap then return face, widths, gap end
    end
end

local function choiceText(v)
    if type(v) == "table" then return table.concat(v, " / ") end
    return tostring(v or "")
end

function PSPConfigDialog:paintTo(bb, x, y)
    local w, h = self.dimen.w, self.dimen.h
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self.theme:getColors()
    local f = self.theme:getFonts(w, h)
    local title, cur_p, tot_p, ratio = getDocHeaderInfo(self.ui)
    self.hits = {}

    -- 1. Franja superior translúcida prerenderizada
    local right_hdr = string.format("(%d/%d)   %s", cur_p, tot_p, os.date("%H:%M"))
    if self:getTopMenu() then
        self.top_h = 0
    else
        self.top_h = self.theme:paintTopStrip(bb, x, y, w, title, right_hdr)
    end

    -- 2. Scrim inferior translúcido prerenderizado (mantiene el libro/manga legible arriba!)
    local rows = self:getVisibleRows()
    local max_vis = math.min(5, math.max(3, #rows))
    local row_h = s(44)
    -- s(128) hasta la primera fila + s(46) de barra de progreso; con menos se perdía siempre la última fila
    local scrim_h = s(128) + max_vis * row_h + s(48)
    scrim_h = math.min(math.floor(h * (self:getTopMenu() and 0.50 or 0.60)), math.max(s(240), scrim_h))
    local scrim_y = y + h - scrim_h
    self.scrim_y = scrim_y
    self.theme:paintBottomScrim(bb, x, scrim_y, w, scrim_h)

    -- 3. Fila de pestañas con iconos Studio PNG + halo radial prerenderizado en el activo
    local tabs = self.config_options or {}
    local ntabs = math.max(1, #tabs)
    local pad_x = s(22)
    local tstep = (w - pad_x * 2) / ntabs
    local icon_y = scrim_y + s(60)
    local active_tab_name = "Ajustes"

    for i = 1, ntabs do
        local tab = tabs[i]
        local cx = x + pad_x + (i - 0.5) * tstep
        local is_act = (i == self.panel_index)
        local ic_name, tab_lbl = mapConfigTabIcon(tab and tab.icon, i, ntabs)
        if is_act then
            active_tab_name = tab_lbl
            self.theme:paintFocusGlow(bb, cx, icon_y, s(68))
        end
        self.theme:paintIcon(bb, cx, icon_y, is_act and s(38) or s(30), ic_name, is_act)
        table.insert(self.hits, {
            x1 = cx - tstep / 2,
            y1 = scrim_y + s(18),
            x2 = cx + tstep / 2,
            y2 = icon_y + s(32),
            cb = function()
                self:onShowConfigPanel(i)
            end,
        })
    end

    -- Nombre de la pestaña activa + botón discreto "Nativo" a la derecha
    local tab_ly = icon_y + s(40)
    local tlw = RenderText:sizeUtf8Text(0, w, f.cat, active_tab_name, true).x
    self.theme:paintText(bb, x + math.floor((w - tlw) / 2), tab_ly, f.cat, active_tab_name, c.fg, w - s(80), c.shadow)

    if self.onOpenNative then
        local nat_lbl = "Nativo ›"
        local nw = RenderText:sizeUtf8Text(0, w, f.small, nat_lbl, true).x
        self.theme:paintText(bb, x + w - pad_x - nw, tab_ly, f.small, nat_lbl, c.sub, nil, c.shadow)
        table.insert(self.hits, {
            x1 = x + w - pad_x - nw - s(20), y1 = tab_ly - s(24), x2 = x + w, y2 = tab_ly + s(14),
            cb = function()
                UIManager:close(self)
                self.onOpenNative()
            end,
        })
    end

    -- 4. Filas reales de opciones del documento (EPUB, PDF o Meguru!) sin cajas, con subrayado blanco PSP
    local list_y = tab_ly + s(28)
    local avail_rows_h = (y + h - s(46)) - list_y
    local vis_count = math.max(1, math.floor(avail_rows_h / row_h))
    if self.row_scroll > math.max(0, #rows - vis_count) then
        self.row_scroll = math.max(0, #rows - vis_count)
    end

    local label_col_w = math.floor(w * 0.36)
    local val_x0 = x + pad_x + label_col_w + s(8)
    local val_area_w = (x + w - pad_x) - val_x0

    for vis = 1, vis_count do
        local r_idx = self.row_scroll + vis
        local item = rows[r_idx]
        if not item then break end

        local ry = list_y + (vis - 1) * row_h + s(18)
        local opt = item.opt
        local row_lbl = tostring((opt.name_text_func and opt.name_text_func(self.configurable, self.document))
            or opt.name_text or (opt.name == "font_size" and "Cuerpo de letra") or opt.name or "")
        self.theme:paintText(bb, x + pad_x, ry, fitFace({ f.sub, f.small }, row_lbl, label_col_w), row_lbl, item.enabled and c.sub or c.dim, label_col_w, c.shadow)

        local choices = item.labels or item.vals or {}
        local function holder(values, labels, pos)
            if opt.name and type(values) == "table" and values[pos] ~= nil then
                return function() self:onMakeDefault(opt.name, row_lbl, values, labels, pos) end
            end
        end
        local nch = #choices
        local sel = self:findSelectedPos(opt, nch)

        local ch_face, ch_widths, ch_gap
        local ch_texts = {}
        if nch > 0 and nch <= 4 and not opt.buttonprogress then
            for ci = 1, nch do ch_texts[ci] = choiceText(choices[ci]) end
            ch_face, ch_widths, ch_gap = layoutChoices({ f.cat, f.sub, f.small }, ch_texts, val_area_w, s(12))
        end

        if ch_face then
            -- Controles horizontales limpios estilo PSP (sin cajas, subrayado blanco en el activo!)
            local bx = val_x0
            for ci = 1, nch do
                local is_sel = (ci == sel)
                local cw = ch_widths[ci]
                local step_w = cw + ch_gap
                local lx = bx + math.floor(ch_gap / 2)
                local col = (not item.enabled) and c.dim or (is_sel and c.fg or c.dim)
                self.theme:paintText(bb, lx, ry, ch_face, ch_texts[ci], col, nil, c.shadow)
                if is_sel and item.enabled then
                    bb:paintRect(lx, ry + s(6), cw, math.max(2, s(2)), c.line)
                end
                if item.enabled then
                    table.insert(self.hits, {
                        x1 = bx, y1 = ry - s(22), x2 = bx + step_w, y2 = ry + s(18),
                        cb = function() self:applyOptionChoice(opt, ci) end,
                        hold_cb = holder(opt.values, choices, ci),
                    })
                end
                bx = bx + step_w
            end
        elseif nch > 0 then
            -- Selector numérico / multipaso limpio: ◄   valor   ►
            local cur_lbl = choiceText(choices[sel] or self:getOptionCurrentValue(opt))
            local left_str = "◄"
            local right_str = "►"
            local val_face = fitFace({ f.cat, f.sub, f.small }, cur_lbl, val_area_w - s(76))
            local lw_c = math.min(val_area_w - s(76), RenderText:sizeUtf8Text(0, math.huge, val_face, cur_lbl, true).x)
            local mid_x = val_x0 + math.floor((val_area_w - lw_c) / 2)

            self.theme:paintText(bb, val_x0 + s(10), ry, f.cat, left_str, item.enabled and c.fg or c.dim, nil, c.shadow)
            self.theme:paintText(bb, mid_x, ry, val_face, cur_lbl, item.enabled and c.fg or c.dim, val_area_w - s(76), c.shadow)
            if item.enabled then
                bb:paintRect(mid_x, ry + s(6), lw_c, math.max(2, s(2)), c.line)
            end
            self.theme:paintText(bb, x + w - pad_x - s(24), ry, f.cat, right_str, item.enabled and c.fg or c.dim, nil, c.shadow)

            if item.enabled then
                local half_v = math.floor(val_area_w / 2)
                -- Se guarda el valor real, que puede no estar entre los de la lista
                local cur = self:getOptionCurrentValue(opt)
                local hold_cur = holder({ cur }, { cur }, 1)
                table.insert(self.hits, {
                    x1 = val_x0, y1 = ry - s(22), x2 = val_x0 + half_v, y2 = ry + s(18),
                    cb = function()
                        if sel > 1 then self:applyOptionChoice(opt, sel - 1) end
                    end,
                    hold_cb = hold_cur,
                })
                table.insert(self.hits, {
                    x1 = val_x0 + half_v, y1 = ry - s(22), x2 = x + w - pad_x, y2 = ry + s(18),
                    cb = function()
                        if sel < nch then self:applyOptionChoice(opt, sel + 1) end
                    end,
                    hold_cb = hold_cur,
                })
            end
        end
    end

    self.can_scroll_down = self.row_scroll + vis_count < #rows
    if self.can_scroll_down then
        self.theme:paintScrollDownTriangle(bb, x + math.floor(w / 2), y + h - s(42))
    end

    -- 5. Barra fina de progreso del libro/manga abajo (igual que captura 06 PSP!)
    local pstr = string.format("%d%%  ·  %d / %d", math.floor(ratio * 100 + 0.5), cur_p, tot_p)
    local pw_txt = RenderText:sizeUtf8Text(0, w, f.small, pstr, true).x
    local py = y + h - s(20)
    self.theme:paintThinProgress(bb, x + pad_x, py - s(5), w - pad_x * 2 - pw_txt - s(16), math.max(4, s(5)), ratio)
    self.theme:paintText(bb, x + w - pad_x - pw_txt, py + s(2), f.small, pstr, c.fg, nil, c.shadow)
end

function PSPConfigDialog:onTap(arg, ges)
    self.opened_by_pan = nil
    local tx, ty = ges.pos.x, ges.pos.y
    if ty > (self.top_h or 0) and ty < (self.scrim_y or 0) then
        UIManager:close(self)
        return true
    end
    for _, h in ipairs(self.hits) do
        if tx >= h.x1 and tx <= h.x2 and ty >= h.y1 and ty <= h.y2 then
            if h.cb then h.cb() end
            return true
        end
    end
    return true
end

-- Mantener pulsada una opción la propone como valor por defecto
function PSPConfigDialog:onHold(arg, ges)
    for _, h in ipairs(self.hits) do
        if h.hold_cb and ges.pos.x >= h.x1 and ges.pos.x <= h.x2 and ges.pos.y >= h.y1 and ges.pos.y <= h.y2 then
            h.hold_cb()
            break
        end
    end
    return true
end

function PSPConfigDialog:onSwipe(arg, ges)
    local dir = ges.direction
    if self.opened_by_pan then
        -- Final del mismo gesto que abrió el panel (KOReader lo abre ya con el dedo en movimiento)
        self.opened_by_pan = nil
        if dir == "north" then return true end
    end
    if dir == "south" then
        if self.row_scroll > 0 then
            self.row_scroll = self.row_scroll - 1
            self:refreshMenuRegion(true)
            return true
        end
        local top = self:getTopMenu()
        if top then UIManager:close(top) end
        return self:onClose()
    elseif dir == "west" then
        -- Las pestañas sin opciones son botones (Información de Meguru): solo se abren tocándolas
        local nxt = self.config_options and self.config_options[self.panel_index + 1]
        if nxt and #(nxt.options or {}) > 0 then
            self:onShowConfigPanel(self.panel_index + 1)
        end
        return true
    elseif dir == "east" then
        if self.panel_index > 1 then
            self:onShowConfigPanel(self.panel_index - 1)
        end
        return true
    elseif dir == "north" then
        if self.can_scroll_down then
            self.row_scroll = self.row_scroll + 1
            self:refreshMenuRegion(true)
        end
        return true
    end
    return false
end

ReaderUI_PSP.PSPConfigDialog = PSPConfigDialog

------------------------------------------------------------------------
-- 2. PSPReaderTopMenu: Menú Superior PSP para cualquier libro o manga
-- Envuelve TODO el tab_item_table real de KOReader + Meguru con estética PSP!
------------------------------------------------------------------------
local PSPReaderTopMenu = InputContainer:extend{
    plugin_path = nil,
    ui = nil,
    tab_item_table = nil,
    tab_index = 1,
    onCloseMenu = nil,
    onOpenNative = nil,
    onGoHome = nil,
}

function PSPReaderTopMenu:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.theme = EXMBTheme:new(self.plugin_path)

    -- Filtrar pestañas vacías sin acción y detectar pestañas de acción directa (como appbar.filebrowser / Biblioteca)
    self.visible_tabs = {}
    for orig_idx, tab in ipairs(self.tab_item_table or {}) do
        if type(tab) == "table" then
            local n_entries = countTabEntries(tab)
            local has_cb = (type(tab.callback) == "function")
            if n_entries > 0 or has_cb then
                table.insert(self.visible_tabs, {
                    orig_idx = orig_idx,
                    tab = tab,
                    is_action = (n_entries == 0 and has_cb),
                    is_canonical = isCanonicalTopTab(tab),
                })
            end
        end
    end

    -- Asignar iconos y etiquetas en 2 pasadas (primero pestañas canónicas, luego extras) para garantizar CERO duplicados
    local used_icons = {}
    for _, vt in ipairs(self.visible_tabs) do
        if vt.is_canonical then
            local ic, lbl = resolveTopTabIcon(vt.tab, vt.is_action)
            vt.icon_name = ic
            vt.label = lbl
            used_icons[ic] = true
        end
    end
    for _, vt in ipairs(self.visible_tabs) do
        if not vt.is_canonical then
            local ic, lbl = resolveTopTabIcon(vt.tab, vt.is_action)
            if used_icons[ic] then
                for _, cand in ipairs(TOP_ICON_FALLBACKS) do
                    if not used_icons[cand] then
                        ic = cand
                        break
                    end
                end
                if lbl == "Ajustes" or lbl == "Texto" then
                    lbl = vt.is_action and "Atajo" or "Extra"
                end
            end
            vt.icon_name = ic
            vt.label = lbl
            used_icons[ic] = true
        end
    end

    -- Seleccionar siempre una pestaña real con lista (nunca abrir en blanco ni auto-disparar un atajo de acción)
    local req_orig = self.tab_index or 1
    local chosen_vis = nil
    for i, vt in ipairs(self.visible_tabs) do
        if vt.orig_idx == req_orig and not vt.is_action and vt.tab.remember ~= false then
            chosen_vis = i
            break
        end
    end
    if not chosen_vis then
        for i, vt in ipairs(self.visible_tabs) do
            if not vt.is_action then
                chosen_vis = i
                break
            end
        end
    end
    self.tab_index = chosen_vis or 1
    local cur_vt = self.visible_tabs[self.tab_index]
    self.last_orig_index = (cur_vt and cur_vt.orig_idx) or 1
    -- Compatibilidad nativa con ReaderMenu:onCloseReaderMenu() que lee self.menu_container[1].last_index
    -- (tiene que ser un Widget de verdad: InputContainer le propaga todos los eventos)
    self[1] = Widget:new{ last_index = self.last_orig_index }

    self.drill_stack = {}
    self.page_offset = 0
    self.focus_idx = 1
    self.hits = {}

    self.ges_events = {
        Tap   = { GestureRange:new{ ges = "tap",   range = self.dimen } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
    end
end

function PSPReaderTopMenu:onCloseWidget()
    if self.theme then self.theme:free() end
    if self.onCloseMenu then pcall(self.onCloseMenu, self.last_orig_index) end
    UIManager:setDirty("all", "flashui")
end

function PSPReaderTopMenu:getConfigDialog()
    return self.ui and self.ui.config and self.ui.config.config_dialog
end

-- Igual que el menú nativo: al usar el menú superior se retira el panel inferior
function PSPReaderTopMenu:closeConfigDialog()
    local cfg = self:getConfigDialog()
    if cfg then UIManager:close(cfg) end
end

function PSPReaderTopMenu:onClose()
    UIManager:close(self)
    self:closeConfigDialog()
    return true
end

function PSPReaderTopMenu:makeProxy()
    local menu = self
    return {
        updateItems = function()
            menu:refreshTopMenuRegion(true)
        end,
        closeMenu = function()
            UIManager:close(menu)
        end,
        onBack = function()
            if #menu.drill_stack > 0 then
                table.remove(menu.drill_stack)
                menu.page_offset = 0
                menu.focus_idx = 1
                menu:refreshTopMenuRegion(true)
            else
                UIManager:close(menu)
            end
        end,
    }
end

function PSPReaderTopMenu:activateTab(vis_idx)
    local vt = self.visible_tabs and self.visible_tabs[vis_idx]
    if not vt then return end
    self:closeConfigDialog()
    local tab = vt.tab
    if vt.is_action then
        UIManager:close(self)
        if type(tab.callback) == "function" then
            UIManager:nextTick(function()
                pcall(tab.callback)
            end)
        end
        return
    end
    self.tab_index = vis_idx
    if tab.remember ~= false then
        self.last_orig_index = vt.orig_idx
        self[1].last_index = self.last_orig_index
    end
    self.drill_stack = {}
    self.page_offset = 0
    self.focus_idx = 1
    if type(tab.callback) == "function" then
        pcall(tab.callback)
    end
    self:refreshTopMenuRegion(true)
end

function PSPReaderTopMenu:getCurrentEntries()
    local raw = nil
    if #self.drill_stack > 0 then
        local top = self.drill_stack[#self.drill_stack]
        raw = top.entries
        if type(top.loader) == "function" then
            local ok, res = pcall(top.loader)
            if ok and type(res) == "table" then raw = res end
        end
    else
        local vt = self.visible_tabs and self.visible_tabs[self.tab_index]
        raw = vt and vt.tab
    end

    local out = {}
    if #self.drill_stack > 0 then
        table.insert(out, {
            title = "◄ Volver",
            is_back = true,
            enabled = true,
        })
    end
    if type(raw) ~= "table" then return out end

    for _, entry in ipairs(raw) do
        if type(entry) == "table" then
            local title = nil
            if type(entry.text_func) == "function" then
                local ok_t, val = pcall(entry.text_func)
                if ok_t then title = val end
            else
                title = entry.text
            end
            if title and title ~= "" and title ~= "KOMenu:separator" then
                local enabled = (entry.enabled ~= false)
                if type(entry.enabled_func) == "function" then
                    local ok_e, en = pcall(entry.enabled_func)
                    if ok_e and en == false then enabled = false end
                end
                local badge = ""
                if type(entry.checked_func) == "function" then
                    local ok_c, chk = pcall(entry.checked_func)
                    if ok_c then badge = chk and "●" or "○" end
                elseif entry.checked ~= nil then
                    badge = entry.checked and "●" or "○"
                elseif entry.sub_item_table or entry.sub_item_table_func then
                    badge = "›"
                end
                table.insert(out, {
                    title = title,
                    badge = badge,
                    enabled = enabled,
                    entry = entry,
                })
            end
        end
    end
    return out
end

function PSPReaderTopMenu:refreshTopMenuRegion(flash)
    local old_y = self.panel_bottom or 0
    UIManager:setDirty("all", function()
        local bot_y = math.max(old_y, self.panel_bottom or self.dimen.h) + Screen:scaleBySize(12)
        return flash and "flashui" or "ui", Geom:new{ x = 0, y = 0, w = self.dimen.w, h = math.min(self.dimen.h, bot_y) }
    end)
end

function PSPReaderTopMenu:activateEntry(item)
    if not item or not item.enabled then return end
    self:closeConfigDialog()
    if item.is_back then
        table.remove(self.drill_stack)
        self.page_offset = 0
        self.focus_idx = 1
        self:refreshTopMenuRegion(true)
        return
    end
    local e = item.entry
    if not e then return end

    local sub = e.sub_item_table
    local loader = nil
    if type(e.sub_item_table_func) == "function" then
        loader = e.sub_item_table_func
        local ok_s, st = pcall(loader)
        if ok_s and type(st) == "table" then sub = st end
    end

    if type(sub) == "table" and #sub > 0 then
        table.insert(self.drill_stack, { title = item.title, entries = sub, loader = loader })
        self.page_offset = 0
        self.focus_idx = 1
        self:refreshTopMenuRegion(true)
        return
    end

    if e.tap_input or e.tap_input_func then
        UIManager:close(self)
        self:onInput(e.tap_input or e.tap_input_func())
        return
    end
    local callback = e.callback or (e.callback_func and e.callback_func())
    if type(callback) == "function" then
        -- Como TouchMenu: las casillas dejan el menú abierto para ver el cambio
        local is_check = e.checked_func ~= nil or e.checked ~= nil
        local keep = e.keep_menu_open or (is_check and not e.check_callback_closes_menu)
        if not keep then
            UIManager:close(self)
        end
        pcall(callback, self:makeProxy())
        if keep then
            self:refreshTopMenuRegion(true)
        end
    end
end

function PSPReaderTopMenu:paintTo(bb, x, y)
    local w, h = self.dimen.w, self.dimen.h
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self.theme:getColors()
    local f = self.theme:getFonts(w, h)
    local title, cur_p, tot_p = getDocHeaderInfo(self.ui)
    self.hits = {}

    -- 1. Franja superior translúcida prerenderizada (‹ KSP OS a la izquierda + pág/hora a la derecha)
    local right_hdr = string.format("(%d/%d)   %s", cur_p, tot_p, os.date("%H:%M"))
    local top_h = self.theme:paintTopStrip(bb, x, y, w, "‹  KSP OS  ·  " .. title, right_hdr)
    table.insert(self.hits, {
        x1 = x, y1 = y, x2 = x + s(135), y2 = y + top_h,
        cb = function()
            UIManager:close(self)
            if self.onGoHome then self.onGoHome() end
        end,
    })

    -- 2. Panel superior oscuro translúcido PSP (Ref captura 06/07 · Pantalla #05)
    local panel_h = math.min(math.floor(h * 0.56), s(430))
    local cfg = self:getConfigDialog()
    if cfg and cfg.scrim_y then
        panel_h = math.min(panel_h, cfg.scrim_y - top_h - s(4)) -- sin pisar el panel inferior abierto
    end
    self.panel_bottom = y + top_h + panel_h
    local panel_bg = self.theme:isPaper() and Blitbuffer.COLOR_GRAY_E or Blitbuffer.COLOR_GRAY_1
    bb:paintRect(x, y + top_h, w, panel_h, panel_bg)
    bb:paintRect(x, self.panel_bottom, w, math.max(2, s(2)), c.line)

    -- 3. Fila de pestañas con iconos Studio PNG + halo radial prerenderizado
    local tabs = self.visible_tabs or {}
    local ntabs = math.max(1, #tabs)
    local pad_x = s(22)
    local tstep = (w - pad_x * 2) / ntabs
    local icon_y = y + top_h + s(38)
    local active_lbl = ""

    for i = 1, #tabs do
        local vt = tabs[i]
        local cx = x + pad_x + (i - 0.5) * tstep
        local is_act = (i == self.tab_index)
        local ic_name = vt.icon_name or "ic_info"
        local lbl = vt.label or ""
        if is_act then
            active_lbl = (#self.drill_stack > 0) and (lbl .. " › " .. self.drill_stack[#self.drill_stack].title) or lbl
            self.theme:paintFocusGlow(bb, cx, icon_y, s(62))
        end
        self.theme:paintIcon(bb, cx, icon_y, is_act and s(34) or s(26), ic_name, is_act)
        table.insert(self.hits, {
            x1 = cx - tstep / 2, y1 = y + top_h, x2 = cx + tstep / 2, y2 = icon_y + s(30),
            cb = function()
                self:activateTab(i)
            end,
        })
    end

    local lbl_y = icon_y + s(36)
    local alw = RenderText:sizeUtf8Text(0, w - s(80), f.cat, active_lbl, true).x
    self.theme:paintText(bb, x + math.floor((w - alw) / 2), lbl_y, f.cat, active_lbl, c.fg, w - s(80), c.shadow)
    bb:paintRect(x + pad_x, lbl_y + s(10), w - pad_x * 2, 1, c.sep)

    -- 4. Lista limpia PSP sin cajas con subrayado blanco en el ítem enfocado
    local entries = self:getCurrentEntries()
    local list_top = lbl_y + s(24)
    local footer_h = s(42)
    local row_h = s(44)
    local vis_n = math.max(1, math.floor((self.panel_bottom - footer_h - list_top) / row_h))

    if self.page_offset > math.max(0, #entries - vis_n) then
        self.page_offset = math.max(0, #entries - vis_n)
    end

    for vis = 1, vis_n do
        local idx = self.page_offset + vis
        local item = entries[idx]
        if not item then break end
        local ry = list_top + (vis - 1) * row_h + s(22)
        local is_act = (idx == self.focus_idx)
        local col = (not item.enabled) and c.dim or (is_act and c.fg or c.sub)

        self.theme:paintText(bb, x + pad_x + s(6), ry, is_act and f.item or f.cat, item.title, col, w - pad_x * 2 - s(46), c.shadow)
        if item.badge and item.badge ~= "" then
            local bw = RenderText:sizeUtf8Text(0, s(40), f.cat, item.badge, true).x
            self.theme:paintText(bb, x + w - pad_x - bw - s(6), ry, f.cat, item.badge, col, nil, c.shadow)
        end
        if is_act and item.enabled then
            bb:paintRect(x + pad_x + s(6), ry + s(7), w - pad_x * 2 - s(12), math.max(2, s(1.8)), c.line)
        end
        table.insert(self.hits, {
            x1 = x, y1 = ry - s(24), x2 = x + w, y2 = ry + s(18),
            cb = function()
                self.focus_idx = idx
                self:activateEntry(item)
            end,
        })
    end

    -- 5. Barra inferior del menú superior (Paginación ▲/▼ + Cerrar libro + Menú nativo)
    local fy = self.panel_bottom - s(14)
    local pg_end_x = x + pad_x
    if #entries > vis_n then
        local pg_str = string.format("▲  %d–%d / %d  ▼", self.page_offset + 1, math.min(#entries, self.page_offset + vis_n), #entries)
        self.theme:paintText(bb, x + pad_x, fy, f.small, pg_str, c.fg, nil, c.shadow)
        pg_end_x = x + pad_x + RenderText:sizeUtf8Text(0, w, f.small, pg_str, true).x
        table.insert(self.hits, {
            x1 = x, y1 = self.panel_bottom - footer_h, x2 = x + s(110), y2 = self.panel_bottom,
            cb = function()
                self.page_offset = math.max(0, self.page_offset - vis_n)
                self.focus_idx = self.page_offset + 1
                self:refreshTopMenuRegion(true)
            end,
        })
        table.insert(self.hits, {
            x1 = x + s(110), y1 = self.panel_bottom - footer_h, x2 = x + s(230), y2 = self.panel_bottom,
            cb = function()
                if self.page_offset + vis_n < #entries then
                    self.page_offset = self.page_offset + vis_n
                    self.focus_idx = self.page_offset + 1
                    self:refreshTopMenuRegion(true)
                end
            end,
        })
    end

    local nat_start_x = x + w - pad_x
    local nl = "Menú nativo KOReader ›"
    local nw = 0
    if self.onOpenNative then
        nw = RenderText:sizeUtf8Text(0, w, f.small, nl, true).x
        nat_start_x = x + w - pad_x - nw
    end

    -- Botón "✕ Cerrar libro": cierra el documento y vuelve al inicio de KSP OS (sin salir de KOReader)
    if self.onGoHome then
        local cl = "✕ Cerrar libro"
        local cw = RenderText:sizeUtf8Text(0, w, f.small, cl, true).x
        local gap_l, gap_r = pg_end_x + s(12), nat_start_x - s(12)
        local cx0 = math.floor((x + w - cw) / 2)
        if cx0 < gap_l then cx0 = gap_l end
        if cx0 + cw > gap_r then cx0 = math.max(gap_l, gap_r - cw) end
        self.theme:paintText(bb, cx0, fy, f.small, cl, c.fg, math.max(s(40), gap_r - cx0), c.shadow)
        table.insert(self.hits, 1, {
            x1 = cx0 - s(14), y1 = self.panel_bottom - footer_h, x2 = cx0 + cw + s(14), y2 = self.panel_bottom,
            cb = function()
                UIManager:close(self)
                self.onGoHome()
            end,
        })
    end

    if self.onOpenNative then
        self.theme:paintText(bb, x + w - pad_x - nw, fy, f.small, nl, c.sub, nil, c.shadow)
        table.insert(self.hits, {
            x1 = x + w - pad_x - nw - s(20), y1 = self.panel_bottom - footer_h, x2 = x + w, y2 = self.panel_bottom,
            cb = function()
                UIManager:close(self)
                self.onOpenNative()
            end,
        })
    end
end

function PSPReaderTopMenu:onTap(arg, ges)
    local tx, ty = ges.pos.x, ges.pos.y
    if ty > (self.panel_bottom or 0) then
        local cfg = self:getConfigDialog()
        if cfg and ty >= (cfg.scrim_y or 0) then
            return false -- lo atiende el panel inferior (is_always_active)
        end
        return self:onClose()
    end
    for _, h in ipairs(self.hits) do
        if tx >= h.x1 and tx <= h.x2 and ty >= h.y1 and ty <= h.y2 then
            if h.cb then h.cb() end
            return true
        end
    end
    return true
end

function PSPReaderTopMenu:onSwipe(arg, ges)
    local dir = ges.direction
    local cfg = self:getConfigDialog()
    if cfg and ges.pos.y >= (cfg.scrim_y or 0) then
        return false
    end
    if dir == "north" then
        return self:onClose()
    elseif dir == "south" then
        -- Al abrir deslizando, KOReader muestra el menú con el "pan" y al levantar el dedo llega este
        -- "swipe": si se deja pasar, el panel inferior lo toma como orden de cerrar los dos
        return true
    elseif dir == "west" then
        local tabs = self.visible_tabs or {}
        for nxt = self.tab_index + 1, #tabs do
            if not tabs[nxt].is_action then
                self:activateTab(nxt)
                break
            end
        end
        return true
    elseif dir == "east" then
        if #self.drill_stack > 0 then
            table.remove(self.drill_stack)
            self.page_offset = 0
            self.focus_idx = 1
            self:refreshTopMenuRegion(true)
        else
            local tabs = self.visible_tabs or {}
            for prv = self.tab_index - 1, 1, -1 do
                if not tabs[prv].is_action then
                    self:activateTab(prv)
                    break
                end
            end
        end
        return true
    end
    return false
end

ReaderUI_PSP.PSPReaderTopMenu = PSPReaderTopMenu

return ReaderUI_PSP
