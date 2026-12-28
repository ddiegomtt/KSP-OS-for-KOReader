local Blitbuffer = require("ffi/blitbuffer")
local BookInfo = require("apps/filemanager/filemanagerbookinfo")
local DataStorage = require("datastorage")
local Device = require("device")
local DocSettings = require("docsettings")
local DocumentRegistry = require("document/documentregistry")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local RenderText = require("ui/rendertext")
local Screen = Device.screen
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")

local EXMBTheme = require("exmb_theme")
local Library = require("exmb_library")

local Dialogs = {}

-- Base común: pantalla completa, toque/deslizar, tecla Atrás y giro de pantalla
local PSPDialog = InputContainer:extend{
    plugin_path = nil,
    theme_id = nil,
    covers_fullscreen = true,
}

function PSPDialog:initDialog()
    self.theme = EXMBTheme:new(self.plugin_path, self.theme_id)
    self:updateDimen()
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
    end
end

function PSPDialog:updateDimen()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.ges_events = {
        Tap   = { GestureRange:new{ ges = "tap",   range = self.dimen } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
end

function PSPDialog:onClose()
    UIManager:close(self)
    return true
end

function PSPDialog:onScreenResize()
    self:updateDimen()
    UIManager:setDirty(self, "full")
    return true
end

function PSPDialog:onSwipe(arg, ges)
    if ges.direction == "east" then
        return self:onClose()
    end
    return false
end

function PSPDialog:onCloseWidget()
    if self.theme then self.theme:free() end
end

Dialogs.PSPDialog = PSPDialog

------------------------------------------------------------------------
-- Helper: ajuste de líneas simple para sinopsis / mensajes largos
------------------------------------------------------------------------
local function wrapLines(text, face, max_w, max_lines)
    if not text or text == "" then return {} end
    local clean = text:gsub("<[^>]+>", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if clean == "" then return {} end

    local lines = {}
    local cur = ""
    for word in clean:gmatch("%S+") do
        local cand = (cur == "") and word or (cur .. " " .. word)
        local w = RenderText:sizeUtf8Text(0, max_w * 2, face, cand, true).x
        if w <= max_w or cur == "" then
            cur = cand
        else
            table.insert(lines, cur)
            cur = word
            if max_lines and #lines >= max_lines then
                lines[#lines] = lines[#lines] .. "…"
                return lines
            end
        end
    end
    if cur ~= "" and (not max_lines or #lines < max_lines) then
        table.insert(lines, cur)
    end
    return lines
end

Dialogs.wrapLines = wrapLines

local function formatBytes(sz)
    if not sz or sz <= 0 then return "" end
    if sz >= 1024 * 1024 then
        return string.format("%.1f MB", sz / (1024 * 1024))
    elseif sz >= 1024 then
        return string.format("%d KB", math.floor(sz / 1024))
    end
    return tostring(sz) .. " B"
end

------------------------------------------------------------------------
-- 1. PSPBookInfoView (Ref Sony 04 Saved Data + 12 · Pantallas #03 / #25)
------------------------------------------------------------------------
local PSPBookInfoView = PSPDialog:extend{
    filepath = nil,
    title = nil,
    onRead = nil,
    onOptions = nil,
    onDelete = nil,
}

function PSPBookInfoView:init()
    self:initDialog()
    self.hit_btns = {}
    self:loadMetadataAndCover()
end

function PSPBookInfoView:loadMetadataAndCover()
    local fp = self.filepath
    local _, fname = util.splitFilePathName(fp or "")
    local ext = fp and fp:match("%.([^%.]+)$") or ""
    self.meta = {
        title = self.title or (fname and fname:gsub("%.[^%.]+$", "")) or "Documento",
        authors = "",
        description = "",
        ext = ext:upper(),
        size_str = "",
        pct = 0,
        status = "Sin empezar",
    }

    if fp and util.fileExists(fp) then
        local sz = lfs.attributes(fp, "size")
        self.meta.size_str = formatBytes(sz)
        self.info = Library.getReadingInfo(fp)

        if DocSettings:hasSidecarFile(fp) then
            local ok_ds, ds = pcall(DocSettings.open, DocSettings, fp)
            if ok_ds and ds then
                local props = ds:readSetting("doc_props")
                if type(props) == "table" then
                    if props.title and props.title ~= "" then self.meta.title = props.title end
                    if props.authors and props.authors ~= "" then self.meta.authors = props.authors end
                    if props.description and props.description ~= "" then self.meta.description = props.description end
                end
                local pct = ds:readSetting("percent_finished")
                if type(pct) == "number" then
                    self.meta.pct = math.max(0, math.min(1, pct))
                end
                local summary = ds:readSetting("summary")
                if type(summary) == "table" and summary.status then
                    local map = { reading = "Leyendo", complete = "Completado", abandoned = "En pausa" }
                    self.meta.status = map[summary.status] or summary.status
                elseif self.meta.pct > 0 then
                    self.meta.status = "Leyendo"
                end
            end
        end

        -- Extraer portada real del documento de forma segura (sin caché LRU)
        local ok_open, doc = pcall(DocumentRegistry.openDocument, DocumentRegistry, fp)
        local loaded = ok_open and doc and true or false
        if loaded and doc.loadDocument then
            -- crengine no da autor, sinopsis ni portada sin cargar antes los metadatos
            local ok_l, res = pcall(doc.loadDocument, doc, false)
            loaded = ok_l and res
        end
        if loaded then
            if self.meta.authors == "" or self.meta.description == "" then
                local ok_p, props = pcall(doc.getProps, doc)
                if ok_p and type(props) == "table" then
                    if props.title and props.title ~= "" and not self.title then self.meta.title = props.title end
                    if self.meta.authors == "" and props.authors then self.meta.authors = props.authors end
                    if self.meta.description == "" and props.description then self.meta.description = props.description end
                end
            end
            if doc.getCoverPageImage then
                local ok_c, cover_bb = pcall(doc.getCoverPageImage, doc)
                if ok_c and cover_bb then
                    local s = function(px) return Screen:scaleBySize(px) end
                    local max_cw = s(176)
                    local max_ch = s(260)
                    self.cover_widget = ImageWidget:new{
                        image = cover_bb,
                        image_disposable = true,
                        width = max_cw,
                        height = max_ch,
                        scale_factor = 0,
                        is_icon = true,
                    }
                end
            end
        end
        if ok_open and doc then
            pcall(doc.close, doc)
            EXMBTheme.dropRenderedPages()
        end
        -- Lo que el usuario haya cambiado en KOReader o desde MangaDex manda sobre el archivo
        local custom = BookInfo.extendProps({}, fp)
        for _, key in ipairs({ "title", "authors", "description" }) do
            if custom[key] then self.meta[key] = custom[key] end
        end
        self.meta.authors = self.meta.authors:gsub("\n", ", ")
    end
end

function PSPBookInfoView:onCloseWidget()
    if self.cover_widget then
        pcall(self.cover_widget.free, self.cover_widget)
        self.cover_widget = nil
    end
    PSPDialog.onCloseWidget(self)
end

function PSPBookInfoView:paintTo(bb, x, y)
    local w, h = self.dimen.w, self.dimen.h
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self.theme:getColors()
    local f = self.theme:getFonts(w, h)
    local is_l = w > h

    self.theme:paintWave(bb, x, y, w, h)
    local top_h = self.theme:paintTopStrip(bb, x, y, w, "Información del libro", nil)

    local pad = s(26)
    local cx = x + pad
    local cy = y + top_h + s(28)
    local box_w, box_h = s(176), s(260)

    -- Portada pegada arriba a la izquierda, con sombra y borde ceñidos a su tamaño real
    local ok, bx, by, real_w, real_h
    if self.cover_widget then
        pcall(self.cover_widget.getSize, self.cover_widget)
        local ok_sz, cw, ch = pcall(function()
            return self.cover_widget:getCurrentWidth(), self.cover_widget:getCurrentHeight()
        end)
        if ok_sz and cw then
            ok, bx, by, real_w, real_h = self.theme:paintCoverImage(bb, cx + cw / 2, cy + ch / 2, self.cover_widget)
        end
    end
    if not ok then
        bx, by, real_w, real_h = cx, cy, box_w, math.min(box_h, math.floor(box_w * 1.44))
        self.theme:paintCoverShadow(bb, bx, by, real_w, real_h)
        bb:paintRect(bx, by, real_w, real_h, self.theme:isPaper() and Blitbuffer.COLOR_GRAY_D or Blitbuffer.COLOR_GRAY_3)
        self.theme:paintIcon(bb, bx + math.floor(real_w / 2), by + math.floor(real_h / 2), s(64), "sub_book", true)
    end
    bb:paintBorder(bx, by, real_w, real_h, math.max(2, s(2)), c.fg, 0)

    -- Metadatos a la derecha sobre la onda (sin cajas pesadas!)
    local rx = cx + real_w + s(24)
    local rw = x + w - rx - pad
    local ty = cy + s(28)

    self.theme:paintText(bb, rx, ty, f.title, self.meta.title, c.fg, rw, c.shadow)
    local line_y = ty + s(12)
    bb:paintRect(rx, line_y, rw, math.max(2, s(2)), c.line)

    local sub_parts = {}
    if self.meta.authors ~= "" then table.insert(sub_parts, self.meta.authors) end
    if self.meta.ext ~= "" then table.insert(sub_parts, self.meta.ext) end
    if self.meta.size_str ~= "" then table.insert(sub_parts, self.meta.size_str) end
    self.theme:paintText(bb, rx, line_y + s(28), f.sub, table.concat(sub_parts, "  ·  "), c.sub, rw, c.shadow)

    local pct_int = math.floor(self.meta.pct * 100 + 0.5)
    local prog_str = string.format("Progreso: %d%%  ·  Estado: %s", pct_int, self.meta.status)
    self.theme:paintText(bb, rx, line_y + s(62), f.cat, prog_str, c.fg, rw, c.shadow)
    self.theme:paintThinProgress(bb, rx, line_y + s(76), rw, math.max(4, s(5)), self.meta.pct)

    -- Ficha estilo "Datos guardados" de PSP
    local info = self.info or {}
    local rows = {}
    if info.last then table.insert(rows, { "Última lectura", os.date("%d/%m/%Y %H:%M", info.last) }) end
    if info.total then table.insert(rows, { "Tiempo leído", Library.formatDuration(info.total) }) end
    if info.left then table.insert(rows, { "Tiempo restante", "~ " .. Library.formatDuration(info.left) }) end
    if (info.highlights or 0) > 0 then table.insert(rows, { "Subrayados", tostring(info.highlights) }) end
    local data_y = line_y + s(84)
    for _, row in ipairs(rows) do
        data_y = data_y + s(24)
        self.theme:paintText(bb, rx, data_y, f.sub, row[1], c.dim, math.floor(rw * 0.48), c.shadow)
        self.theme:paintText(bb, rx + math.floor(rw * 0.5), data_y, f.sub, row[2], c.fg, math.floor(rw * 0.5), c.shadow)
    end

    -- Sinopsis limpia flotando sobre la onda
    local desc_y = math.max(cy + real_h + s(34), (#rows > 0 and data_y or line_y + s(90)) + s(34))
    local desc_text = (self.meta.description ~= "")
        and self.meta.description
        or ("Archivo: " .. (self.filepath or ""))
    local lines = wrapLines(desc_text, f.sub, w - pad * 2, is_l and 4 or 8)
    for idx, ln in ipairs(lines) do
        local ly = desc_y + (idx - 1) * s(26)
        if ly < y + h - s(72) then
            self.theme:paintText(bb, x + pad, ly, f.sub, ln, c.fg, w - pad * 2, c.shadow)
        end
    end

    local actions = {
        { label = "✕ Leer ahora", cb = function()
            UIManager:close(self)
            if self.onRead then self.onRead(self.filepath) end
        end },
    }
    if self.onDelete then
        table.insert(actions, {
            label = "□ Eliminar",
            cb = function()
                UIManager:close(self)
                self.onDelete(self.filepath, self.meta.title)
            end,
        })
    elseif self.onOptions then
        table.insert(actions, {
            label = "△ Opciones",
            cb = function()
                UIManager:close(self)
                self.onOptions(self.filepath)
            end,
        })
    end
    table.insert(actions, {
        label = "○ Volver",
        cb = function()
            UIManager:close(self)
        end,
    })

    self:paintActions(bb, x, y, actions)
    self.theme:applyContrast(bb)
end

-- Botonera inferior oficial PSP (táctil!)
function PSPBookInfoView:paintActions(bb, x, y, actions)
    local w, h = self.dimen.w, self.dimen.h
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self.theme:getColors()
    local f = self.theme:getFonts(w, h)
    local pad = s(26)
    local legend_y = y + h - s(56)
    self.hit_btns = {}
    local col_w = math.floor((w - pad * 2) / #actions)
    for i, act in ipairs(actions) do
        local bx = x + pad + (i - 1) * col_w
        local lw = RenderText:sizeUtf8Text(0, col_w, f.cat, act.label, true).x
        local lx = bx + math.floor((col_w - lw) / 2)
        self.theme:paintText(bb, lx, legend_y + s(28), f.cat, act.label, c.fg, col_w, c.shadow)
        if i == 1 then
            bb:paintRect(lx, legend_y + s(35), lw, math.max(2, s(2)), c.line)
        end
        table.insert(self.hit_btns, { x1 = bx, y1 = legend_y - s(10), x2 = bx + col_w, y2 = y + h, cb = act.cb })
    end
end

function PSPBookInfoView:onTap(arg, ges)
    local tx, ty = ges.pos.x, ges.pos.y
    for _, b in ipairs(self.hit_btns) do
        if tx >= b.x1 and tx <= b.x2 and ty >= b.y1 and ty <= b.y2 then
            if b.cb then b.cb() end
            return true
        end
    end
    return true
end

Dialogs.PSPBookInfoView = PSPBookInfoView

------------------------------------------------------------------------
-- PSPInfoView: ficha de solo texto (Información de Meguru, Novedades)
------------------------------------------------------------------------
local PSPInfoView = PSPBookInfoView:extend{
    header = nil,
    title = nil,
    ratio = nil,      -- 0..1: dibuja la barra de progreso
    progress = nil,   -- texto junto al porcentaje
    rows = nil,       -- { { etiqueta, valor }, ... }
    paragraphs = nil, -- { texto, ... }
    actions = nil,    -- { { label, cb }, ... }
}

function PSPInfoView:init()
    self:initDialog()
    self.hit_btns = {}
end

function PSPInfoView:paintTo(bb, x, y)
    local w, h = self.dimen.w, self.dimen.h
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self.theme:getColors()
    local f = self.theme:getFonts(w, h)
    local px, pw = x + s(36), w - s(72)
    local bottom = y + h - s(76)

    self.theme:paintWave(bb, x, y, w, h)
    local ty = y + self.theme:paintTopStrip(bb, x, y, w, self.header, nil) + s(44)
    for _, ln in ipairs(wrapLines(self.title, f.title, pw, 2)) do
        self.theme:paintText(bb, px, ty, f.title, ln, c.fg, pw, c.shadow)
        ty = ty + s(30)
    end
    bb:paintRect(px, ty - s(18), pw, math.max(2, s(2)), c.line)
    ty = ty + s(14)
    if self.ratio then
        local text = string.format("%s  ·  %d%%", self.progress, math.floor(self.ratio * 100 + 0.5))
        self.theme:paintText(bb, px, ty, f.cat, text, c.fg, pw, c.shadow)
        self.theme:paintThinProgress(bb, px, ty + s(14), pw, math.max(4, s(5)), self.ratio)
        ty = ty + s(52)
    end
    for _, row in ipairs(self.rows or {}) do
        if ty > bottom then break end
        self.theme:paintText(bb, px, ty, f.sub, row[1], c.dim, math.floor(pw * 0.28), c.shadow)
        self.theme:paintText(bb, px + math.floor(pw * 0.3), ty, f.sub, row[2], c.fg, math.floor(pw * 0.7), c.shadow)
        ty = ty + s(28)
    end
    ty = ty + s(10)
    for _, text in ipairs(self.paragraphs or {}) do
        local max_lines = math.floor((bottom - ty) / s(26)) + 1
        if max_lines < 1 then break end
        for _, ln in ipairs(wrapLines(text, f.sub, pw, max_lines)) do
            self.theme:paintText(bb, px, ty, f.sub, ln, c.fg, pw, c.shadow)
            ty = ty + s(26)
        end
        ty = ty + s(12)
    end
    self:paintActions(bb, x, y, self.actions)
    self.theme:applyContrast(bb)
end

Dialogs.PSPInfoView = PSPInfoView

------------------------------------------------------------------------
-- 2. PSPFrontlightView (Ref Sony 11 & 13 · Pantalla #20 Brillo y Calidez)
------------------------------------------------------------------------
local PSPFrontlightView = PSPDialog:extend{
    onDone = nil,
}

function PSPFrontlightView:init()
    self:initDialog()
    self.powerd = Device:hasFrontlight() and Device:getPowerDevice() or nil
    self.hits = {}
end

function PSPFrontlightView:readState()
    local has_fl = Device:hasFrontlight()
    local fl_on, fl_int, fl_max = false, 0, 24
    local has_warm = has_fl and Device:hasNaturalLight()
    local fl_warm, warm_max = 0, 100
    if has_fl and self.powerd then
        local ok_on, v_on = pcall(self.powerd.isFrontlightOn, self.powerd)
        if ok_on then fl_on = v_on end
        local ok_i, v_i = pcall(self.powerd.frontlightIntensity, self.powerd)
        if ok_i and v_i then fl_int = v_i end
        if self.powerd.fl_max and self.powerd.fl_max > 0 then fl_max = self.powerd.fl_max end
        if has_warm and self.powerd.frontlightWarmth then
            local ok_w, v_w = pcall(self.powerd.frontlightWarmth, self.powerd)
            if ok_w and v_w then fl_warm = v_w end
        end
        if self.powerd.fl_warmth_max and self.powerd.fl_warmth_max > 0 then
            warm_max = self.powerd.fl_warmth_max
        end
    end
    return has_fl, fl_on, fl_int, fl_max, has_warm, fl_warm, warm_max
end

function PSPFrontlightView:setIntensity(val)
    if not self.powerd then return end
    local _, _, _, fl_max = self:readState()
    local clamped = math.max(0, math.min(fl_max, math.floor(val + 0.5)))
    pcall(self.powerd.setIntensity, self.powerd, clamped)
    UIManager:setDirty(self, "ui")
end

function PSPFrontlightView:setWarmth(val)
    if not self.powerd or not Device:hasNaturalLight() or not self.powerd.setWarmth then return end
    local _, _, _, _, _, _, warm_max = self:readState()
    local clamped = math.max(0, math.min(warm_max, math.floor(val + 0.5)))
    pcall(self.powerd.setWarmth, self.powerd, clamped)
    UIManager:setDirty(self, "ui")
end

function PSPFrontlightView:onCloseWidget()
    PSPDialog.onCloseWidget(self)
    if self.onDone then self.onDone() end
end

function PSPFrontlightView:paintTo(bb, x, y)
    local w, h = self.dimen.w, self.dimen.h
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self.theme:getColors()
    local f = self.theme:getFonts(w, h)
    local has_fl, fl_on, fl_int, fl_max, has_warm, fl_warm, warm_max = self:readState()

    self.hits = {}
    self.theme:paintWave(bb, x, y, w, h)
    local top_h = self.theme:paintTopStrip(bb, x, y, w, has_fl and "Brillo, calidez y contraste" or "Contraste del tema", nil)

    local is_l = (w > h)
    local pad = s(44)
    local fw = w - pad * 2
    local cur_y = y + top_h + s(is_l and 42 or 52)
    local gap_sec = s(is_l and 54 or 68)
    local bar_h = math.max(6, s(7))

    if has_fl then
        -- 1. BRILLO (Slider + Presets rápidos)
        self.theme:paintText(bb, x + pad, cur_y, f.cat, "1. Brillo", c.sub, fw, c.shadow)
        local val_str = string.format("◄   %d / %d   ►", fl_int, fl_max)
        local vw = RenderText:sizeUtf8Text(0, fw, f.cat, val_str, true).x
        local vx = x + w - pad - vw
        self.theme:paintText(bb, vx, cur_y, f.cat, val_str, c.fg, nil, c.shadow)

        local fl_step = (fl_max >= 80) and 5 or 1
        table.insert(self.hits, {
            x1 = vx - s(16), y1 = cur_y - s(28), x2 = vx + math.floor(vw / 2), y2 = cur_y + s(12),
            cb = function() self:setIntensity(fl_int - fl_step) end,
        })
        table.insert(self.hits, {
            x1 = vx + math.floor(vw / 2), y1 = cur_y - s(28), x2 = x + w - pad + s(16), y2 = cur_y + s(12),
            cb = function() self:setIntensity(fl_int + fl_step) end,
        })

        local bar_y = cur_y + s(16)
        self.theme:paintThinProgress(bb, x + pad, bar_y, fw, bar_h, fl_max > 0 and (fl_int / fl_max) or 0)
        table.insert(self.hits, {
            x1 = x + pad, y1 = bar_y - s(18), x2 = x + pad + fw, y2 = bar_y + bar_h + s(18),
            cb = function(tx)
                local ratio = (tx - (x + pad)) / math.max(1, fw)
                self:setIntensity(ratio * fl_max)
            end,
        })

        cur_y = bar_y + s(is_l and 40 or 46)
        local presets = {
            { label = "Mín", val = 1 },
            { label = "25%", val = math.floor(fl_max * 0.25 + 0.5) },
            { label = "50%", val = math.floor(fl_max * 0.50 + 0.5) },
            { label = "75%", val = math.floor(fl_max * 0.75 + 0.5) },
            { label = "Máx", val = fl_max },
        }
        local pcol = math.floor(fw / #presets)
        for i, pr in ipairs(presets) do
            local bx = x + pad + (i - 1) * pcol
            local lw = RenderText:sizeUtf8Text(0, pcol, f.sub, pr.label, true).x
            local lx = bx + math.floor((pcol - lw) / 2)
            local is_cur = (math.abs(fl_int - pr.val) <= fl_step) and fl_on
            self.theme:paintText(bb, lx, cur_y, f.sub, pr.label, is_cur and c.fg or c.dim, pcol, c.shadow)
            if is_cur then
                bb:paintRect(lx, cur_y + s(7), lw, math.max(2, s(2)), c.line)
            end
            table.insert(self.hits, {
                x1 = bx, y1 = cur_y - s(24), x2 = bx + pcol, y2 = cur_y + s(20),
                cb = function() self:setIntensity(pr.val) end,
            })
        end

        cur_y = cur_y + gap_sec

        -- 2. CALIDEZ (Natural Light)
        if has_warm then
            local warm_pct = math.floor((fl_warm / math.max(1, warm_max)) * 100 + 0.5)
            local w_step = (warm_max >= 50) and 5 or 1
            self.theme:paintText(bb, x + pad, cur_y, f.cat, "2. Calidez", c.sub, fw, c.shadow)
            local w_str = string.format("◄   %d%%   ►", warm_pct)
            local ww = RenderText:sizeUtf8Text(0, fw, f.cat, w_str, true).x
            local wx = x + w - pad - ww
            self.theme:paintText(bb, wx, cur_y, f.cat, w_str, c.fg, nil, c.shadow)

            table.insert(self.hits, {
                x1 = wx - s(16), y1 = cur_y - s(28), x2 = wx + math.floor(ww / 2), y2 = cur_y + s(12),
                cb = function() self:setWarmth(fl_warm - w_step) end,
            })
            table.insert(self.hits, {
                x1 = wx + math.floor(ww / 2), y1 = cur_y - s(28), x2 = x + w - pad + s(16), y2 = cur_y + s(12),
                cb = function() self:setWarmth(fl_warm + w_step) end,
            })

            local wbar_y = cur_y + s(16)
            self.theme:paintThinProgress(bb, x + pad, wbar_y, fw, bar_h, fl_warm / math.max(1, warm_max))
            table.insert(self.hits, {
                x1 = x + pad, y1 = wbar_y - s(18), x2 = x + pad + fw, y2 = wbar_y + bar_h + s(18),
                cb = function(tx)
                    local ratio = (tx - (x + pad)) / math.max(1, fw)
                    self:setWarmth(ratio * warm_max)
                end,
            })
            cur_y = wbar_y + gap_sec
        end

        -- 3. LUZ FRONTAL (Checkbox cuadrado oficial PSP)
        local csz = s(24)
        self.theme:paintCheckbox(bb, x + pad, cur_y - csz + s(4), csz, fl_on)
        self.theme:paintText(bb, x + pad + csz + s(16), cur_y, f.item,
            fl_on and "3. Luz frontal: Encendida" or "3. Luz frontal: Apagada",
            c.fg, fw - csz, c.shadow)
        table.insert(self.hits, {
            x1 = x + pad, y1 = cur_y - s(28), x2 = x + w - pad, y2 = cur_y + s(20),
            cb = function()
                if self.powerd and self.powerd.toggleFrontlight then
                    pcall(self.powerd.toggleFrontlight, self.powerd)
                    UIManager:setDirty(self, "ui")
                end
            end,
        })

        cur_y = cur_y + gap_sec
    end

    -- 4. CONTRASTE DEL TEMA (Barra deslizable global 0%..100% sobre TODO el tema!)
    local cur_ct = EXMBTheme.getThemeContrast()
    self.theme:paintText(bb, x + pad, cur_y, f.cat, has_fl and "4. Contraste del tema" or "Contraste del tema", c.sub, fw, c.shadow)
    local ct_str = string.format("◄   %d%%   ►", cur_ct)
    local ctw = RenderText:sizeUtf8Text(0, fw, f.cat, ct_str, true).x
    local ctx = x + w - pad - ctw
    self.theme:paintText(bb, ctx, cur_y, f.cat, ct_str, c.fg, nil, c.shadow)

    table.insert(self.hits, {
        x1 = ctx - s(16), y1 = cur_y - s(28), x2 = ctx + math.floor(ctw / 2), y2 = cur_y + s(12),
        cb = function()
            EXMBTheme.setThemeContrast(cur_ct - 5)
            UIManager:setDirty(self, "ui")
        end,
    })
    table.insert(self.hits, {
        x1 = ctx + math.floor(ctw / 2), y1 = cur_y - s(28), x2 = x + w - pad + s(16), y2 = cur_y + s(12),
        cb = function()
            EXMBTheme.setThemeContrast(cur_ct + 5)
            UIManager:setDirty(self, "ui")
        end,
    })

    local ctbar_y = cur_y + s(16)
    self.theme:paintThinProgress(bb, x + pad, ctbar_y, fw, bar_h, cur_ct / 100)
    table.insert(self.hits, {
        x1 = x + pad, y1 = ctbar_y - s(18), x2 = x + pad + fw, y2 = ctbar_y + bar_h + s(18),
        cb = function(tx)
            local ratio = (tx - (x + pad)) / math.max(1, fw)
            EXMBTheme.setThemeContrast(ratio * 100)
            UIManager:setDirty(self, "ui")
        end,
    })

    local ctp_y = ctbar_y + s(is_l and 38 or 44)
    local ct_presets = {
        { label = "Suave 25%",  val = 25 },
        { label = "Normal 50%", val = 50 },
        { label = "Alto 75%",   val = 75 },
        { label = "Máx 100%",   val = 100 },
    }
    local ctcol = math.floor(fw / #ct_presets)
    for i, cp in ipairs(ct_presets) do
        local bx = x + pad + (i - 1) * ctcol
        local lw = RenderText:sizeUtf8Text(0, ctcol, f.sub, cp.label, true).x
        local lx = bx + math.floor((ctcol - lw) / 2)
        local is_cur = math.abs(cur_ct - cp.val) <= 2
        self.theme:paintText(bb, lx, ctp_y, f.sub, cp.label, is_cur and c.fg or c.dim, ctcol, c.shadow)
        if is_cur then
            bb:paintRect(lx, ctp_y + s(7), lw, math.max(2, s(2)), c.line)
        end
        table.insert(self.hits, {
            x1 = bx, y1 = ctp_y - s(24), x2 = bx + ctcol, y2 = ctp_y + s(20),
            cb = function()
                EXMBTheme.setThemeContrast(cp.val)
                UIManager:setDirty(self, "ui")
            end,
        })
    end

    -- Pie centrado oficial PSP (tocar cierra)
    self.theme:paintBottomLegend(bb, x, y, w, h, "✕ Listo     ○ Volver")
    table.insert(self.hits, {
        x1 = x, y1 = y + h - s(64), x2 = x + w, y2 = y + h,
        cb = function() UIManager:close(self) end,
    })

    -- Aplicar contraste en vivo a toda la pantalla para previsualizar el ajuste al instante
    self.theme:applyContrast(bb)
end

function PSPFrontlightView:onTap(arg, ges)
    local tx, ty = ges.pos.x, ges.pos.y
    for _, h in ipairs(self.hits) do
        if tx >= h.x1 and tx <= h.x2 and ty >= h.y1 and ty <= h.y2 then
            if h.cb then h.cb(tx, ty) end
            return true
        end
    end
    return true
end

Dialogs.PSPFrontlightView = PSPFrontlightView

------------------------------------------------------------------------
-- 3. PSPConfirmDialog (Ref Sony 12 System Update · Pantalla #16)
------------------------------------------------------------------------
local PSPConfirmDialog = PSPDialog:extend{
    header = "Confirmación",
    message = "¿Deseas continuar?",
    ok_text = "Sí",
    cancel_text = "No, cancelar",
    onConfirm = nil,
    onCancel = nil,
}

function PSPConfirmDialog:init()
    self:initDialog()
    self.hits = {}
end

function PSPConfirmDialog:paintTo(bb, x, y)
    local w, h = self.dimen.w, self.dimen.h
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self.theme:getColors()
    local f = self.theme:getFonts(w, h)
    self.hits = {}

    self.theme:paintWave(bb, x, y, w, h)
    self.theme:paintTopStrip(bb, x, y, w, self.header, nil)

    local lines = wrapLines(self.message, f.title, w - s(80), 4)
    local qy = y + math.floor(h * 0.34)
    for i, ln in ipairs(lines) do
        local lw = RenderText:sizeUtf8Text(0, w, f.title, ln, true).x
        self.theme:paintText(bb, x + math.floor((w - lw) / 2), qy + (i - 1) * s(34), f.title, ln, c.fg, w - s(64), c.shadow)
    end

    local o1y = y + math.floor(h * 0.50)
    local w1 = RenderText:sizeUtf8Text(0, w, f.item, self.ok_text, true).x
    local x1 = x + math.floor((w - w1) / 2)
    self.theme:paintText(bb, x1, o1y, f.item, self.ok_text, c.fg, w - s(64), c.shadow)
    bb:paintRect(x1, o1y + s(9), w1, math.max(2, s(2)), c.line)
    table.insert(self.hits, {
        x1 = x + s(40), y1 = o1y - s(28), x2 = x + w - s(40), y2 = o1y + s(24),
        cb = function()
            UIManager:close(self)
            if self.onConfirm then self.onConfirm() end
        end,
    })

    local o2y = o1y + s(62)
    local w2 = RenderText:sizeUtf8Text(0, w, f.item, self.cancel_text, true).x
    local x2 = x + math.floor((w - w2) / 2)
    self.theme:paintText(bb, x2, o2y, f.item, self.cancel_text, c.dim, w - s(64), c.shadow)
    table.insert(self.hits, {
        x1 = x + s(40), y1 = o2y - s(28), x2 = x + w - s(40), y2 = o2y + s(24),
        cb = function()
            UIManager:close(self)
            if self.onCancel then self.onCancel() end
        end,
    })

    -- Leyenda táctil. ○ / Atrás / deslizar solo descartan: onCancel es la segunda opción
    -- (en "Salir" lleva a KOReader nativo) y solo se ejecuta tocándola.
    self.theme:paintBottomLegend(bb, x, y, w, h, "✕ Aceptar     ○ Cancelar")
    local mid = x + math.floor(w / 2)
    table.insert(self.hits, { x1 = x, y1 = y + h - s(56), x2 = mid, y2 = y + h, cb = self.hits[1].cb })
    table.insert(self.hits, { x1 = mid, y1 = y + h - s(56), x2 = x + w, y2 = y + h, cb = function() self:onClose() end })
    self.theme:applyContrast(bb)
end

function PSPConfirmDialog:onTap(arg, ges)
    local tx, ty = ges.pos.x, ges.pos.y
    for _, h in ipairs(self.hits) do
        if tx >= h.x1 and tx <= h.x2 and ty >= h.y1 and ty <= h.y2 then
            h.cb()
            return true
        end
    end
    return true
end

Dialogs.PSPConfirmDialog = PSPConfirmDialog

------------------------------------------------------------------------
-- 4. PSPWallpaperPickerView (Selector de fondo de pantalla y tema PSP)
------------------------------------------------------------------------
local PSPWallpaperPickerView = PSPDialog:extend{
    onApplied = nil,
}

function PSPWallpaperPickerView:init()
    self:initDialog()
    self.entries = self:buildEntries()
    self.focus_idx = 1
    self.scroll_offset = 0
    self.hits = {}

    local cur_wp = EXMBTheme.getCustomWallpaper()
    for i, e in ipairs(self.entries) do
        if cur_wp ~= "" and e.custom_path == cur_wp then
            self.focus_idx = i
            break
        elseif cur_wp == "" and e.theme_preset == self:getSavedPreset() then
            self.focus_idx = i
            break
        end
    end
end

function PSPWallpaperPickerView:getSavedPreset()
    return EXMBTheme.isMonthTheme() and EXMBTheme.MONTH_THEME or self.theme.theme
end

function PSPWallpaperPickerView:buildEntries()
    local list = {
        {
            title = "Original · Color del mes",
            sub = "Como en PSP: cambia solo el día 1 de cada mes",
            theme_preset = EXMBTheme.MONTH_THEME,
            custom_path = "",
            icon = "cat_manga",
        },
        {
            title = "Onda Horizonte · Oscuro",
            sub = "Onda S cristalina 16 grises E-Ink (V + H)",
            theme_preset = "horizon_dark",
            custom_path = "",
            icon = "cat_manga",
        },
        {
            title = "Onda Horizonte · Plata",
            sub = "Onda S tono plata PSP 16 grises (V + H)",
            theme_preset = "horizon_silver",
            custom_path = "",
            icon = "cat_manga",
        },
        {
            title = "Onda Horizonte · Claro",
            sub = "Onda S papel E-Ink claro con iconos oscuros (V + H)",
            theme_preset = "horizon_paper",
            custom_path = "",
            icon = "cat_manga",
        },
        {
            title = "Onda Niebla · Oscuro",
            sub = "Onda ascendente biselada oscura 16 grises (V + H)",
            theme_preset = "mist_dark",
            custom_path = "",
            icon = "cat_manga",
        },
        {
            title = "Onda Niebla · Plata",
            sub = "Onda ascendente tono plata PSP 16 grises (V + H)",
            theme_preset = "mist_silver",
            custom_path = "",
            icon = "cat_manga",
        },
        {
            title = "Onda Niebla · Claro",
            sub = "Onda ascendente papel claro con iconos oscuros (V + H)",
            theme_preset = "mist_paper",
            custom_path = "",
            icon = "cat_manga",
        },
        {
            title = "Onda Clásico · Oscuro",
            sub = "3 cintas PSP clásicas oscuras 16 grises (V + H)",
            theme_preset = "classic",
            custom_path = "",
            icon = "cat_manga",
        },
        {
            title = "Onda Clásico · Plata",
            sub = "3 cintas PSP clásicas plata 16 grises (V + H)",
            theme_preset = "silver",
            custom_path = "",
            icon = "cat_manga",
        },
        {
            title = "Onda Clásico · Claro",
            sub = "3 cintas PSP papel claro con iconos oscuros (V + H)",
            theme_preset = "paper",
            custom_path = "",
            icon = "cat_manga",
        },
    }

    -- Buscar imágenes personalizadas en carpetas comunes de cualquier dispositivo KOReader
    local root = EXMBTheme.getStorageRoot()
    local ko_dir = DataStorage:getFullDataDir()
    local search_dirs = {
        root .. "/wallpapers",
        root .. "/Wallpapers",
        root .. "/Pictures",
        ko_dir .. "/backgrounds",
        ko_dir .. "/screensavers",
        self.plugin_path .. "/assets/bg/custom",
    }
    local seen = {}
    local img_exts = { png = true, jpg = true, jpeg = true, bmp = true }

    for _, dir in ipairs(search_dirs) do
        if lfs.attributes(dir, "mode") == "directory" then
            local names = {}
            for name in lfs.dir(dir) do
                if name ~= "." and name ~= ".." and name:sub(1, 1) ~= "." then
                    local ext = name:match("%.([^%.]+)$")
                    if ext and img_exts[ext:lower()] then
                        table.insert(names, name)
                    end
                end
            end
            table.sort(names, function(a, b) return a:lower() < b:lower() end)
            for _, name in ipairs(names) do
                local full = dir .. "/" .. name
                if not seen[full] then
                    seen[full] = true
                    table.insert(list, {
                        title = name:gsub("%.[^%.]+$", ""),
                        sub = "Imagen propia · " .. dir,
                        custom_path = full,
                        icon = "sub_folder",
                    })
                end
            end
        end
    end

    return list
end

function PSPWallpaperPickerView:applyEntry(entry)
    if not entry then return end
    if entry.theme_preset then
        if G_reader_settings then
            G_reader_settings:saveSetting(EXMBTheme.THEME_KEY, entry.theme_preset)
        end
        EXMBTheme.setCustomWallpaper("")
        self.theme:setTheme(EXMBTheme.getSavedTheme())
    elseif entry.custom_path and entry.custom_path ~= "" then
        EXMBTheme.setCustomWallpaper(entry.custom_path)
    end
    if self.onApplied then
        self.onApplied(self.theme.theme)
    end
    UIManager:setDirty(self, "full")
end

function PSPWallpaperPickerView:paintTo(bb, x, y)
    local w, h = self.dimen.w, self.dimen.h
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self.theme:getColors()
    local f = self.theme:getFonts(w, h)
    self.hits = {}

    self.theme:paintWave(bb, x, y, w, h)
    local top_h = self.theme:paintTopStrip(bb, x, y, w, "Fondo de pantalla · KSP OS", nil)

    local pad = s(34)
    local cur_wp = EXMBTheme.getCustomWallpaper()
    local list_top = y + top_h + s(32)
    local list_bot = y + h - s(92)
    local row_h = s(68)
    local max_vis = math.max(3, math.floor((list_bot - list_top) / row_h))

    if self.focus_idx <= self.scroll_offset then
        self.scroll_offset = math.max(0, self.focus_idx - 1)
    elseif self.focus_idx > self.scroll_offset + max_vis then
        self.scroll_offset = self.focus_idx - max_vis
    end

    for vis = 1, max_vis do
        local idx = self.scroll_offset + vis
        local e = self.entries[idx]
        if not e then break end

        local ry = list_top + (vis - 1) * row_h + s(26)
        local is_active = (idx == self.focus_idx)
        local is_selected = (cur_wp ~= "" and e.custom_path == cur_wp)
            or (cur_wp == "" and e.theme_preset == self:getSavedPreset())

        if is_active then
            self.theme:paintSublevelTriangle(bb, x + pad - s(16), ry - s(4))
        end
        self.theme:paintIcon(bb, x + pad + s(16), ry - s(2), s(34), e.icon, is_active)

        local tx = x + pad + s(48)
        local max_tw = w - tx - pad
        local title_txt = (is_selected and "● " or "") .. e.title
        self.theme:paintText(bb, tx, ry - s(6), is_active and f.title or f.item, title_txt, is_active and c.fg or c.dim, max_tw, c.shadow)

        if is_active then
            bb:paintRect(tx, ry + s(3), max_tw, math.max(2, s(2)), c.line)
        end
        self.theme:paintText(bb, tx, ry + s(22), f.small, e.sub, is_active and c.sub or c.dim, max_tw, c.shadow)

        table.insert(self.hits, {
            x1 = x, y1 = ry - s(30), x2 = x + w, y2 = ry + s(34),
            cb = function()
                self.focus_idx = idx
                self:applyEntry(e)
            end,
        })
    end

    -- Nota discreta para añadir imágenes propias
    local hint = "Añade fondos .png/.jpg en " .. EXMBTheme.getStorageRoot() .. "/wallpapers"
    local hw = RenderText:sizeUtf8Text(0, w - s(32), f.small, hint, true).x
    self.theme:paintText(bb, x + math.floor((w - hw) / 2), y + h - s(56), f.small, hint, c.sub, w - s(32), c.shadow)

    self.theme:paintBottomLegend(bb, x, y, w, h, "✕ Toca un fondo para aplicarlo     ○ Volver")
    table.insert(self.hits, {
        x1 = x, y1 = y + h - s(48), x2 = x + w, y2 = y + h,
        cb = function() UIManager:close(self) end,
    })
    self.theme:applyContrast(bb)
end

function PSPWallpaperPickerView:onTap(arg, ges)
    local tx, ty = ges.pos.x, ges.pos.y
    for _, h in ipairs(self.hits) do
        if tx >= h.x1 and tx <= h.x2 and ty >= h.y1 and ty <= h.y2 then
            if h.cb then h.cb() end
            return true
        end
    end
    return true
end

function PSPWallpaperPickerView:onSwipe(arg, ges)
    if ges.direction == "east" then
        return self:onClose()
    elseif ges.direction == "north" and self.focus_idx < #self.entries then
        self.focus_idx = self.focus_idx + 1
        UIManager:setDirty(self, "ui")
        return true
    elseif ges.direction == "south" and self.focus_idx > 1 then
        self.focus_idx = self.focus_idx - 1
        UIManager:setDirty(self, "ui")
        return true
    end
    return false
end

Dialogs.PSPWallpaperPickerView = PSPWallpaperPickerView

return Dialogs
