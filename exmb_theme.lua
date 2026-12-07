local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local ImageWidget = require("ui/widget/imagewidget")
local RenderText = require("ui/rendertext")
local Screen = Device.screen
local util = require("util")

local EXMBTheme = {}
EXMBTheme.__index = EXMBTheme

EXMBTheme.THEME_KEY = "exmb_theme"
EXMBTheme.THEMES = { "classic", "silver", "paper" }
EXMBTheme.THEME_LABELS = {
    classic = "PSP Clásico Oscuro",
    silver  = "PSP Plata Oficial",
    paper   = "Papel E-Ink Claro",
}

function EXMBTheme.normalizeTheme(t)
    if t == "silver" or t == "paper" or t == "classic" then
        return t
    end
    -- Compatibilidad con la clave anterior "psp"
    return "classic"
end

function EXMBTheme.getSavedTheme()
    local raw = G_reader_settings and G_reader_settings:readSetting(EXMBTheme.THEME_KEY) or "classic"
    return EXMBTheme.normalizeTheme(raw)
end

function EXMBTheme.cycleTheme(current)
    local cur = EXMBTheme.normalizeTheme(current)
    for i, id in ipairs(EXMBTheme.THEMES) do
        if id == cur then
            local nxt = EXMBTheme.THEMES[(i % #EXMBTheme.THEMES) + 1]
            if G_reader_settings then
                G_reader_settings:saveSetting(EXMBTheme.THEME_KEY, nxt)
            end
            return nxt
        end
    end
    return "classic"
end

function EXMBTheme:new(plugin_path, theme)
    local o = setmetatable({}, self)
    o.plugin_path = plugin_path
    o.assets_dir = plugin_path .. "/assets"
    o.theme = EXMBTheme.normalizeTheme(theme or EXMBTheme.getSavedTheme())
    o.cache = {}
    o.bg_widget = nil
    o.bg_key = nil
    o.fonts = nil
    o.fonts_landscape = nil
    return o
end

function EXMBTheme:setTheme(new_theme)
    local norm = EXMBTheme.normalizeTheme(new_theme)
    if norm ~= self.theme then
        self.theme = norm
        self:clearCache()
    end
end

function EXMBTheme:isPaper()
    return self.theme == "paper"
end

function EXMBTheme:getLabel()
    return EXMBTheme.THEME_LABELS[self.theme] or "PSP Clásico Oscuro"
end

function EXMBTheme:getColors()
    if self.theme == "paper" then
        return {
            bg_fallback = Blitbuffer.COLOR_WHITE,
            fg          = Blitbuffer.COLOR_BLACK,
            dim         = Blitbuffer.COLOR_GRAY_5,
            sub         = Blitbuffer.COLOR_GRAY_3,
            line        = Blitbuffer.COLOR_BLACK,
            sep         = Blitbuffer.COLOR_GRAY_9,
            track       = Blitbuffer.COLOR_GRAY_B,
            fill_bar    = Blitbuffer.COLOR_BLACK,
            shadow      = false,
            shadow_col  = Blitbuffer.COLOR_GRAY_B,
        }
    elseif self.theme == "silver" then
        return {
            bg_fallback = Blitbuffer.COLOR_GRAY_B,
            fg          = Blitbuffer.COLOR_WHITE,
            dim         = Blitbuffer.COLOR_GRAY_E,
            sub         = Blitbuffer.COLOR_WHITE,
            line        = Blitbuffer.COLOR_WHITE,
            sep         = Blitbuffer.COLOR_GRAY_C,
            track       = Blitbuffer.COLOR_GRAY_7,
            fill_bar    = Blitbuffer.COLOR_WHITE,
            shadow      = true,
            shadow_col  = Blitbuffer.COLOR_GRAY_3,
        }
    else
        -- classic
        return {
            bg_fallback = Blitbuffer.COLOR_GRAY_2,
            fg          = Blitbuffer.COLOR_WHITE,
            dim         = Blitbuffer.COLOR_GRAY_B,
            sub         = Blitbuffer.COLOR_GRAY_D,
            line        = Blitbuffer.COLOR_WHITE,
            sep         = Blitbuffer.COLOR_GRAY_6,
            track       = Blitbuffer.COLOR_GRAY_6,
            fill_bar    = Blitbuffer.COLOR_WHITE,
            shadow      = true,
            shadow_col  = Blitbuffer.COLOR_GRAY_1,
        }
    end
end

function EXMBTheme:getFonts(w, h)
    local is_landscape = (w or Screen:getWidth()) > (h or Screen:getHeight())
    if self.fonts and self.fonts_landscape == is_landscape then
        return self.fonts
    end
    local psp_font = self.assets_dir .. "/fonts/FOT-NewRodin.ttf"
    local has_custom = util.fileExists(psp_font)
    local function face(fallback_name, sz)
        if has_custom then
            return Font:getFace(psp_font, sz)
        end
        return Font:getFace(fallback_name, sz)
    end
    self.fonts = {
        hero   = face("cfont",         is_landscape and 32 or 28),
        title  = face("cfont",         is_landscape and 24 or 22),
        item   = face("smallinfofont", is_landscape and 20 or 19),
        cat    = face("smallinfofont", is_landscape and 18 or 17),
        sub    = face("smallinfofont", is_landscape and 15 or 15),
        small  = face("x_smallinfofont", is_landscape and 14 or 13),
        stat   = face("smallinfofont", is_landscape and 18 or 17),
    }
    self.fonts_landscape = is_landscape
    return self.fonts
end

function EXMBTheme:clearCache()
    if self.bg_widget then
        pcall(self.bg_widget.free, self.bg_widget)
        self.bg_widget = nil
        self.bg_key = nil
    end
    for _, img in pairs(self.cache) do
        pcall(img.free, img)
    end
    self.cache = {}
end

function EXMBTheme:free()
    self:clearCache()
    self.fonts = nil
end

function EXMBTheme:_getImage(path, w, h, alpha, is_icon, scale_factor)
    if not path or not util.fileExists(path) then return nil end
    local key = string.format("%s@%dx%d@%s", path, w or 0, h or 0, tostring(scale_factor or "fit"))
    if not self.cache[key] then
        self.cache[key] = ImageWidget:new{
            file = path,
            file_do_cache = false, -- Nunca desborda el ImageCache LRU global
            width = w,
            height = h,
            scale_factor = scale_factor,
            alpha = alpha and true or false,
            is_icon = is_icon and true or false,
        }
    end
    return self.cache[key]
end

------------------------------------------------------------------------
-- 1. Fondo Onda PSP prerenderizado (PNG 8-bit opaco)
------------------------------------------------------------------------
function EXMBTheme:paintWave(bb, x, y, w, h)
    local c = self:getColors()
    bb:paintRect(x, y, w, h, c.bg_fallback)

    local orient = (w > h) and "landscape" or "portrait"
    local key = self.theme .. "_" .. orient .. "_" .. w .. "x" .. h
    if self.bg_key ~= key then
        if self.bg_widget then
            pcall(self.bg_widget.free, self.bg_widget)
            self.bg_widget = nil
        end
        local f = self.assets_dir .. "/bg/wave_" .. self.theme .. "_" .. orient .. ".png"
        if not util.fileExists(f) then
            f = self.assets_dir .. "/bg/wave_" .. self.theme .. "_portrait.png"
        end
        if util.fileExists(f) then
            self.bg_widget = ImageWidget:new{
                file = f,
                file_do_cache = false,
                width = w,
                height = h,
                scale_factor = 0,
                alpha = false,
                is_icon = true,
            }
            self.bg_key = key
        end
    end
    if self.bg_widget then
        local ok = pcall(self.bg_widget.paintTo, self.bg_widget, bb, x, y)
        if not ok then
            pcall(self.bg_widget.free, self.bg_widget)
            self.bg_widget = nil
            self.bg_key = nil
        end
    end
end

------------------------------------------------------------------------
-- 2. Iconos Studio prerenderizados (160x160 RGBA PNG con sombra Gaussiana)
------------------------------------------------------------------------
function EXMBTheme:paintIcon(bb, cx, cy, sz, name, is_active)
    if not name then return false end
    local variant
    if self:isPaper() then
        variant = is_active and "paper_active" or "paper_dim"
    else
        variant = is_active and "psp_active" or "psp_dim"
    end
    local path = self.assets_dir .. "/icons/" .. variant .. "/" .. name .. ".png"
    local img = self:_getImage(path, sz, sz, true, true, nil)
    if img then
        local half = math.floor(sz / 2)
        return pcall(img.paintTo, img, bb, math.floor(cx - half), math.floor(cy - half))
    end
    return false
end

------------------------------------------------------------------------
-- 3. Elementos Translúcidos y Sombras Prerenderizadas (UI Chrome)
------------------------------------------------------------------------

-- Panel Lateral Derecho Oficial PSP (capturas 03, 04, 05)
-- Usa tira prerenderizada de 32px con sombra Gaussiana izquierda + bisel interior + cristal translúcido
function EXMBTheme:paintRightPanelBackdrop(bb, panel_x, y, panel_w, h)
    local shadow_ext = math.max(16, math.floor(panel_w * 0.09))
    local total_w = panel_w + shadow_ext
    local slice_h = 32
    local path = self.assets_dir .. "/ui/panel_right_" .. self.theme .. ".png"
    local strip = self:_getImage(path, total_w, slice_h, true, true, nil)
    if strip then
        local draw_x = panel_x - shadow_ext
        local cy = y
        local end_y = y + h
        while cy < end_y do
            local ok = pcall(strip.paintTo, strip, bb, draw_x, cy)
            if not ok then break end
            cy = cy + slice_h
        end
        return true
    end
    -- Fallback seguro si faltase el PNG
    local fallback_col = self:isPaper() and Blitbuffer.COLOR_GRAY_E or Blitbuffer.COLOR_GRAY_2
    bb:paintRect(panel_x, y, panel_w, h, fallback_col)
    return false
end

-- Franja Superior Translúcida Oficial PSP (capturas 06, 08, 09, 11, 12, 13)
function EXMBTheme:paintTopStrip(bb, x, y, w, left_title, right_text)
    local s = function(px) return Screen:scaleBySize(px) end
    local bar_h = s(46)
    local total_h = s(56) -- incluye los 10px de sombra suave inferior prerenderizada
    local path = self.assets_dir .. "/ui/top_strip_" .. self.theme .. ".png"
    local strip = self:_getImage(path, w, total_h, true, true, nil)
    if strip then
        pcall(strip.paintTo, strip, bb, x, y)
    else
        local c = self:getColors()
        bb:paintRect(x, y, w, bar_h, self:isPaper() and Blitbuffer.COLOR_GRAY_D or Blitbuffer.COLOR_GRAY_2)
        bb:paintRect(x, y + bar_h, w, 1, c.sep)
    end

    local c = self:getColors()
    local f = self:getFonts(w, Screen:getHeight())
    local text_y = y + math.floor(bar_h * 0.68)
    if left_title and left_title ~= "" then
        self:paintText(bb, x + s(18), text_y, f.stat, left_title, c.fg, math.floor(w * 0.62), c.shadow)
    end
    if right_text and right_text ~= "" then
        local rw = RenderText:sizeUtf8Text(0, w, f.stat, right_text, true).x
        self:paintText(bb, x + w - rw - s(18), text_y, f.stat, right_text, c.fg, nil, c.shadow)
    else
        self:paintStatusClock(bb, x, y, w, bar_h)
    end
    return bar_h
end

-- Scrim Translúcido Inferior Prerenderizado (Paneles Control Media / Lector)
function EXMBTheme:paintBottomScrim(bb, x, y, w, h)
    local path = self.assets_dir .. "/ui/bottom_scrim_" .. self.theme .. ".png"
    local img = self:_getImage(path, w, h, true, true, nil)
    if img then
        return pcall(img.paintTo, img, bb, x, y)
    end
    bb:paintRect(x, y, w, h, self:isPaper() and Blitbuffer.COLOR_GRAY_E or Blitbuffer.COLOR_GRAY_1)
    return false
end

-- Halo Radial Gaussiano detrás del icono activo (capturas 06, 07, 08)
function EXMBTheme:paintFocusGlow(bb, cx, cy, sz)
    local fname = self:isPaper() and "focus_glow_paper.png" or "focus_glow_psp.png"
    local path = self.assets_dir .. "/ui/" .. fname
    local img = self:_getImage(path, sz, sz, true, true, nil)
    if img then
        local half = math.floor(sz / 2)
        return pcall(img.paintTo, img, bb, math.floor(cx - half), math.floor(cy - half))
    end
    return false
end

-- Sombra Gaussiana prerenderizada detrás de portadas (captura 04 Saved Data)
function EXMBTheme:paintCoverShadow(bb, cx, cy, cw, ch)
    local pad_x = math.max(12, math.floor(cw * 0.14))
    local pad_y = math.max(12, math.floor(ch * 0.10))
    local sw = cw + pad_x * 2
    local sh = ch + pad_y * 2
    local path = self.assets_dir .. "/ui/cover_shadow.png"
    local img = self:_getImage(path, sw, sh, true, true, nil)
    if img then
        return pcall(img.paintTo, img, bb, cx - pad_x, cy - pad_y)
    end
    return false
end

------------------------------------------------------------------------
-- 4. Primitivas Limpias Fieles a Sony PSP
------------------------------------------------------------------------
function EXMBTheme:paintText(bb, x, y, face, text, color, max_w, with_shadow)
    if not text or text == "" then return end
    if with_shadow then
        local sh = math.max(1, Screen:scaleBySize(1))
        local c = self:getColors()
        RenderText:renderUtf8Text(bb, x + sh, y + sh, face, text, true, false, c.shadow_col, max_w)
    end
    RenderText:renderUtf8Text(bb, x, y, face, text, true, false, color, max_w)
end

function EXMBTheme:paintBattery(bb, bx, by, batt)
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self:getColors()
    local bw = s(34)
    local bh = s(19)
    local stroke = math.max(2, s(2))

    if c.shadow then
        bb:paintBorder(bx + 2, by + 2, bw, bh, stroke, c.shadow_col, 0)
    end
    bb:paintBorder(bx, by, bw, bh, stroke, c.fg, 0)
    bb:paintRect(bx - s(3), by + math.floor(bh * 0.26), s(3), math.max(4, math.floor(bh * 0.48)), c.fg)

    local bars = 0
    if batt >= 68 then
        bars = 3
    elseif batt >= 34 then
        bars = 2
    elseif batt >= 10 then
        bars = 1
    end

    local pad = stroke + math.max(2, s(2))
    local gap = math.max(2, s(2))
    local inner_w = bw - pad * 2
    local inner_h = bh - pad * 2
    local bar_w = math.floor((inner_w - gap * 2) / 3)
    for i = 0, bars - 1 do
        local rx = bx + bw - pad - bar_w - i * (bar_w + gap)
        bb:paintRect(rx, by + pad, bar_w, inner_h, c.fg)
    end
end

function EXMBTheme:paintStatusClock(bb, x, y, w, container_h)
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self:getColors()
    local f = self:getFonts(w, Screen:getHeight())
    local batt = 100
    if Device:hasBattery() then
        local powerd = Device:getPowerDevice()
        if powerd and powerd.getCapacity then
            local ok, v = pcall(powerd.getCapacity, powerd)
            if ok and v then batt = v end
        end
    end

    local status_str = os.date("%d/%m %H:%M")
    local stat_w = RenderText:sizeUtf8Text(0, w, f.stat, status_str, true).x
    local batt_w = s(38)
    local margin_r = math.floor(w * 0.02)
    local stat_y = container_h and (y + math.floor(container_h * 0.68)) or (y + math.max(s(32), math.floor(Screen:getHeight() * 0.06)))

    self:paintText(bb, x + w - stat_w - batt_w - margin_r - s(8), stat_y, f.stat, status_str, c.fg, nil, c.shadow)
    self:paintBattery(bb, x + w - batt_w - margin_r + s(4), stat_y - s(16), batt)

    return {
        x1 = x + w - stat_w - batt_w - margin_r - s(24),
        y1 = y,
        x2 = x + w,
        y2 = stat_y + s(20),
    }
end

-- Triángulo blanco ◄ de subnivel PSP (capturas 03 y 05)
function EXMBTheme:paintSublevelTriangle(bb, cx, cy)
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self:getColors()
    local half_h = s(7)
    local tri_w = s(10)
    for dy = -half_h, half_h do
        local ratio = 1.0 - (math.abs(dy) / math.max(1, half_h))
        local row_w = math.max(1, math.floor(tri_w * ratio))
        local rx = cx + tri_w - row_w
        if c.shadow then
            bb:paintRect(rx + 2, cy + dy + 2, row_w, 1, c.shadow_col)
        end
        bb:paintRect(rx, cy + dy, row_w, 1, c.fg)
    end
end

-- Triángulo blanco ▼ de desplazamiento al fondo del panel derecho (captura 05)
function EXMBTheme:paintScrollDownTriangle(bb, cx, cy)
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self:getColors()
    local tri_h = s(7)
    local half_w = s(6)
    for dy = 0, tri_h do
        local ratio = 1.0 - (dy / math.max(1, tri_h))
        local row_w = math.max(1, math.floor(half_w * 2 * ratio))
        bb:paintRect(cx - math.floor(row_w / 2), cy + dy, row_w, 1, c.fg)
    end
end

-- Leyenda inferior centrada oficial PSP (capturas 11 y 12: "✕ Aceptar   ○ Volver")
function EXMBTheme:paintBottomLegend(bb, x, y, w, h, text)
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self:getColors()
    local f = self:getFonts(w, h)
    local lw = RenderText:sizeUtf8Text(0, w, f.sub, text, true).x
    local lx = x + math.floor((w - lw) / 2)
    local ly = y + h - s(24)
    self:paintText(bb, lx, ly, f.sub, text, c.fg, w - s(32), c.shadow)
end

-- Barra fina de progreso estilo reproductor/sistema PSP
function EXMBTheme:paintThinProgress(bb, x, y, w, h, ratio)
    local c = self:getColors()
    local r = math.max(0, math.min(1, ratio or 0))
    bb:paintRect(x, y, w, h, c.track)
    local fw = math.floor(w * r)
    if fw > 0 then
        bb:paintRect(x, y, fw, h, c.fill_bar)
    end
end

-- Checkbox cuadrado oficial PSP (captura 11)
function EXMBTheme:paintCheckbox(bb, x, y, sz, checked)
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self:getColors()
    local st = math.max(2, s(1.5))
    bb:paintBorder(x, y, sz, sz, st, c.fg, 0)
    if checked then
        local pad = math.max(4, math.floor(sz * 0.24))
        bb:paintRect(x + pad, y + pad, sz - pad * 2, sz - pad * 2, c.fg)
    end
end

return EXMBTheme
