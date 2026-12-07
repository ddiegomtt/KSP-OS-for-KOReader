local Blitbuffer = require("ffi/blitbuffer")
local DataStorage = require("datastorage")
local Device = require("device")
local DocumentRegistry = require("document/documentregistry")
local Font = require("ui/font")
local ImageWidget = require("ui/widget/imagewidget")
local RenderImage = require("ui/renderimage")
local RenderText = require("ui/rendertext")
local Screen = Device.screen
local ffi = require("ffi")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")

local EXMBTheme = {}

------------------------------------------------------------------------
-- Barra de estado/reloj de Kindle (pillow) sobre KSP OS
-- koreader.sh solo la oculta en algunos casos (p. ej. no si se lanza
-- desde KPVBooklet más de una vez). La ocultamos y la restauramos al salir.
------------------------------------------------------------------------
local kspos_pillow_hidden = false

function EXMBTheme.hideKindleStatusBar()
    if kspos_pillow_hidden or not Device:isKindle() then return end
    -- koreader.sh ya se encargó: no tocar nada (él lo restaura al salir)
    if os.getenv("PILLOW_HARD_DISABLED") == "yes" or os.getenv("PILLOW_SOFT_DISABLED") == "yes" then return end
    kspos_pillow_hidden = true
    os.execute([[(command -v lipc-set-prop >/dev/null 2>&1 && { lipc-set-prop com.lab126.pillow interrogatePillow '{"pillowId": "default_status_bar", "function": "nativeBridge.hideMe();"}'; lipc-set-prop com.lab126.pillow disableEnablePillow disable; }) >/dev/null 2>&1 &]])
end

function EXMBTheme.restoreKindleStatusBar()
    if not kspos_pillow_hidden then return end
    kspos_pillow_hidden = false
    os.execute([[(command -v lipc-set-prop >/dev/null 2>&1 && { lipc-set-prop com.lab126.pillow disableEnablePillow enable; lipc-set-prop com.lab126.pillow interrogatePillow '{"pillowId": "default_status_bar", "function": "nativeBridge.showMe();"}'; }) >/dev/null 2>&1]])
end
EXMBTheme.__index = EXMBTheme

EXMBTheme.THEME_KEY = "exmb_theme"
EXMBTheme.CUSTOM_BG_KEY = "exmb_custom_wallpaper"
EXMBTheme.BOOT_STYLE_KEY = "kspos_boot_style"
EXMBTheme.CONTRAST_KEY = "kspos_theme_contrast"

local contrast_lut_cache = {}

function EXMBTheme.getThemeContrast()
    local v = G_reader_settings and G_reader_settings:readSetting(EXMBTheme.CONTRAST_KEY)
    v = tonumber(v)
    if not v then return 50 end
    return math.max(0, math.min(100, math.floor(v + 0.5)))
end

function EXMBTheme.setThemeContrast(val)
    local v = math.max(0, math.min(100, math.floor((tonumber(val) or 50) + 0.5)))
    if G_reader_settings then
        G_reader_settings:saveSetting(EXMBTheme.CONTRAST_KEY, v)
    end
    return v
end

local function getContrastLUT(level)
    if level == 50 then return nil end
    local cached = contrast_lut_cache[level]
    if cached then return cached end
    local lut = ffi.new("uint8_t[256]")
    local delta = (level - 50) / 50.0
    local k = (delta >= 0) and (1.0 + delta * 1.40) or (1.0 + delta * 0.62)
    for i = 0, 255 do
        local nv = math.floor((i - 128.0) * k + 128.0 + 0.5)
        if nv < 0 then nv = 0 elseif nv > 255 then nv = 255 end
        lut[i] = nv
    end
    contrast_lut_cache[level] = lut
    return lut
end

-- Detecta la raíz de almacenamiento del usuario en cualquier plataforma KOReader
-- (Kindle, Kobo, PocketBook, Android/Boox, Cervantes, Linux/macOS Desktop)
function EXMBTheme.getStorageRoot()
    local candidates = {}
    if Device.home_dir and Device.home_dir ~= "" then
        table.insert(candidates, Device.home_dir)
    end
    if Device:isKindle() then
        table.insert(candidates, "/mnt/us")
    elseif Device:isKobo() then
        table.insert(candidates, "/mnt/onboard")
    elseif Device:isPocketBook() then
        table.insert(candidates, "/mnt/ext1")
    elseif Device:isAndroid() then
        table.insert(candidates, "/sdcard")
        table.insert(candidates, "/storage/emulated/0")
    end
    local home_set = G_reader_settings and G_reader_settings:readSetting("home_dir")
    if home_set and home_set ~= "" then table.insert(candidates, home_set) end
    local env_home = os.getenv("HOME")
    if env_home and env_home ~= "" then table.insert(candidates, env_home) end
    table.insert(candidates, "/mnt/us")
    table.insert(candidates, "/mnt/onboard")
    table.insert(candidates, DataStorage:getFullDataDir())

    for _, dir in ipairs(candidates) do
        if dir and lfs.attributes(dir, "mode") == "directory" then
            return dir:gsub("/+$", "")
        end
    end
    return DataStorage:getFullDataDir()
end

function EXMBTheme.supportsKindleBootAutostart()
    return Device:isKindle()
        and lfs.attributes("/etc/upstart", "mode") == "directory"
        and lfs.attributes("/mnt/us/koreader/koreader.sh", "mode") == "file"
end

-- Aplica curva de contraste global (0..100, 50=normal) a TODO el tema en BB8, RGB32 y RGB24
function EXMBTheme:applyContrast(bb, rx, ry, rw, rh)
    local level = EXMBTheme.getThemeContrast()
    if level == 50 or not bb then return end
    local lut = getContrastLUT(level)
    if not lut then return end
    pcall(function()
        local btype = bb:getType()
        local bpp = 0
        if btype == Blitbuffer.TYPE_BB8 then
            bpp = 1
        elseif btype == Blitbuffer.TYPE_BBRGB32 then
            bpp = 4
        elseif btype == Blitbuffer.TYPE_BBRGB24 then
            bpp = 3
        else
            return
        end
        local data = bb.data
        if not data then return end
        local stride = tonumber(bb.stride)
        local bw = tonumber(bb.w)
        local bh = tonumber(bb.h)
        local x0, y0, x1, y1 = 0, 0, bw - 1, bh - 1
        if rx and ry and rw and rh and bb.getPhysicalRect then
            local px, py, pw, ph = bb:getPhysicalRect(rx, ry, rw, rh)
            x0 = math.max(0, px)
            y0 = math.max(0, py)
            x1 = math.min(bw - 1, px + pw - 1)
            y1 = math.min(bh - 1, py + ph - 1)
        end
        if bpp == 1 then
            for py = y0, y1 do
                local row = data + py * stride
                for px = x0, x1 do
                    row[px] = lut[row[px]]
                end
            end
        elseif bpp == 4 then
            for py = y0, y1 do
                local row = data + py * stride
                for px = x0, x1 do
                    local off = px * 4
                    row[off]     = lut[row[off]]
                    row[off + 1] = lut[row[off + 1]]
                    row[off + 2] = lut[row[off + 2]]
                end
            end
        else
            for py = y0, y1 do
                local row = data + py * stride
                for px = x0, x1 do
                    local off = px * 3
                    row[off]     = lut[row[off]]
                    row[off + 1] = lut[row[off + 1]]
                    row[off + 2] = lut[row[off + 2]]
                end
            end
        end
    end)
end
EXMBTheme.THEMES = {
    "classic", "silver", "paper",
    "horizon_dark", "horizon_silver", "horizon_paper",
    "mist_dark", "mist_silver", "mist_paper",
}
EXMBTheme.THEME_LABELS = {
    classic        = "Clásico · Oscuro",
    silver         = "Clásico · Plata",
    paper          = "Clásico · Claro",
    horizon_dark   = "Horizonte · Oscuro",
    horizon_silver = "Horizonte · Plata",
    horizon_paper  = "Horizonte · Claro",
    mist_dark      = "Niebla · Oscuro",
    mist_silver    = "Niebla · Plata",
    mist_paper     = "Niebla · Claro",
}
EXMBTheme.BOOT_STYLES = {
    "horizon_dark", "horizon_silver", "horizon_paper",
    "mist_dark", "mist_silver", "mist_paper",
    "classic",
}
EXMBTheme.BOOT_STYLE_LABELS = {
    horizon_dark   = "Horizonte · Oscuro",
    horizon_silver = "Horizonte · Plata",
    horizon_paper  = "Horizonte · Claro",
    mist_dark      = "Niebla · Oscuro",
    mist_silver    = "Niebla · Plata",
    mist_paper     = "Niebla · Claro",
    classic        = "Clásico · Oscuro",
}

function EXMBTheme.normalizeTheme(t)
    if t == "horizon" then return "horizon_dark" end
    if t == "mist" then return "mist_paper" end
    if t and EXMBTheme.THEME_LABELS[t] then
        return t
    end
    return "classic"
end

-- Tono visual del tema ("classic" = oscuro, "silver" = plata, "paper" = claro)
function EXMBTheme.getToneOf(t)
    local norm = EXMBTheme.normalizeTheme(t)
    if norm == "paper" or norm == "horizon_paper" or norm == "mist_paper" then
        return "paper"
    elseif norm == "silver" or norm == "horizon_silver" or norm == "mist_silver" then
        return "silver"
    end
    return "classic"
end

-- Familia de ondas del tema ("classic", "horizon", "mist")
function EXMBTheme.getWaveFamilyOf(t)
    local norm = EXMBTheme.normalizeTheme(t)
    if norm:sub(1, 8) == "horizon_" then return "horizon" end
    if norm:sub(1, 5) == "mist_" then return "mist" end
    return "classic"
end

-- Combina una familia de onda con un contraste/tono ("dark", "silver", "paper")
function EXMBTheme.composeTheme(family, tone)
    if family == "horizon" or family == "mist" then
        local suffix = (tone == "paper") and "paper" or ((tone == "silver") and "silver" or "dark")
        return family .. "_" .. suffix
    end
    if tone == "paper" then return "paper" end
    if tone == "silver" then return "silver" end
    return "classic"
end

function EXMBTheme.setThemeContrastTone(tone)
    local fam = EXMBTheme.getWaveFamilyOf(EXMBTheme.getSavedTheme())
    local nxt = EXMBTheme.composeTheme(fam, tone)
    if G_reader_settings then
        G_reader_settings:saveSetting(EXMBTheme.THEME_KEY, nxt)
    end
    EXMBTheme.setCustomWallpaper("")
    return nxt
end

function EXMBTheme.getBootStyle()
    local s = G_reader_settings and G_reader_settings:readSetting(EXMBTheme.BOOT_STYLE_KEY) or "horizon_dark"
    if s == "horizon" then s = "horizon_dark" end
    if s == "mist" then s = "mist_paper" end
    if not EXMBTheme.BOOT_STYLE_LABELS[s] then s = "horizon_dark" end
    return s
end

local function copyBinaryFile(src, dst)
    local fin = io.open(src, "rb")
    if not fin then return false end
    local data = fin:read("*a")
    fin:close()
    local fout = io.open(dst, "wb")
    if not fout then return false end
    fout:write(data)
    fout:close()
    return true
end

function EXMBTheme.applyBootStyle(plugin_path, style_id)
    if not EXMBTheme.BOOT_STYLE_LABELS[style_id] then style_id = "horizon_dark" end
    if G_reader_settings then
        G_reader_settings:saveSetting(EXMBTheme.BOOT_STYLE_KEY, style_id)
    end
    if plugin_path then
        local src = plugin_path .. "/assets/boot/boot_" .. style_id .. ".png"
        if util.fileExists(src) then
            copyBinaryFile(src, plugin_path .. "/assets/boot/boot_ksp.png")
            if lfs.attributes("/mnt/us/koreader", "mode") == "directory" then
                copyBinaryFile(src, "/mnt/us/koreader/boot_ksp.png")
            end
        end
    end
    return style_id
end

function EXMBTheme.cycleBootStyle(plugin_path)
    local cur = EXMBTheme.getBootStyle()
    for i, id in ipairs(EXMBTheme.BOOT_STYLES) do
        if id == cur then
            local nxt = EXMBTheme.BOOT_STYLES[(i % #EXMBTheme.BOOT_STYLES) + 1]
            return EXMBTheme.applyBootStyle(plugin_path, nxt)
        end
    end
    return EXMBTheme.applyBootStyle(plugin_path, "horizon_dark")
end

function EXMBTheme.getSavedTheme()
    local raw = G_reader_settings and G_reader_settings:readSetting(EXMBTheme.THEME_KEY) or "classic"
    return EXMBTheme.normalizeTheme(raw)
end

function EXMBTheme.getCustomWallpaper()
    local wp = G_reader_settings and G_reader_settings:readSetting(EXMBTheme.CUSTOM_BG_KEY) or ""
    if type(wp) == "string" and wp ~= "" and util.fileExists(wp) then
        return wp
    end
    return ""
end

function EXMBTheme.setCustomWallpaper(path)
    if G_reader_settings then
        G_reader_settings:saveSetting(EXMBTheme.CUSTOM_BG_KEY, path or "")
    end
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
    o.cover_cache = {}
    o.cover_order = {}
    o.cover_missing = {}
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

function EXMBTheme:getTone()
    return EXMBTheme.getToneOf(self.theme)
end

function EXMBTheme:isPaper()
    return self:getTone() == "paper"
end

function EXMBTheme:getLabel()
    return EXMBTheme.THEME_LABELS[self.theme] or "Clásico · Oscuro"
end

function EXMBTheme:getColors()
    local tone = self:getTone()
    if tone == "paper" then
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
    elseif tone == "silver" then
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
    for _, img in pairs(self.cover_cache) do
        pcall(img.free, img)
    end
    self.cover_cache = {}
    self.cover_order = {}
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

    local custom_wp = EXMBTheme.getCustomWallpaper()
    local orient = (w > h) and "landscape" or "portrait"
    local key = (custom_wp ~= "" and ("custom:" .. custom_wp) or (self.theme .. "_" .. orient)) .. "_" .. w .. "x" .. h
    if self.bg_key ~= key then
        if self.bg_widget then
            pcall(self.bg_widget.free, self.bg_widget)
            self.bg_widget = nil
        end
        local f = (custom_wp ~= "") and custom_wp or (self.assets_dir .. "/bg/wave_" .. self.theme .. "_" .. orient .. ".png")
        if not util.fileExists(f) then
            f = self.assets_dir .. "/bg/wave_" .. self.theme .. "_portrait.png"
        end
        if util.fileExists(f) then
            self.bg_widget = ImageWidget:new{
                file = f,
                file_do_cache = false,
                width = w,
                height = h,
                scale_factor = nil, -- Estira limpio a pantalla completa en cualquier relación de aspecto (3:4, 9:20, 16:9)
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
-- 1B. Logo oficial KSP OS arriba a la izquierda (geometría exacta PSP)
------------------------------------------------------------------------
function EXMBTheme:paintKSPLogoTopLeft(bb, x, y, w)
    local s = function(px) return Screen:scaleBySize(px) end
    local fname = self:isPaper() and "logo_ksp_paper.png" or "logo_ksp_psp.png"
    local path = self.assets_dir .. "/ui/" .. fname
    local lw = s(174)
    local lh = math.max(16, math.floor(lw * (110 / 565)))
    local margin_l = math.floor(w * 0.028)
    local lx = x + margin_l
    local ly = y + s(18)
    local img = self:_getImage(path, lw, lh, true, true, nil)
    if img then
        pcall(img.paintTo, img, bb, lx, ly)
    end
    return ly + lh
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
    local path = self.assets_dir .. "/ui/panel_right_" .. self:getTone() .. ".png"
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
    local path = self.assets_dir .. "/ui/top_strip_" .. self:getTone() .. ".png"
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
    local path = self.assets_dir .. "/ui/bottom_scrim_" .. self:getTone() .. ".png"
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
-- 3B. Carátulas reales estilo menú de juegos PSP (ICON0) con caché en disco
------------------------------------------------------------------------
local function simpleHash(str)
    local h1, h2 = 5381, 2166136261
    for i = 1, #str do
        local b = str:byte(i)
        h1 = (h1 * 33 + b) % 4294967291
        h2 = ((h2 * 16777619) + b) % 4294967291
    end
    return string.format("%08x%08x", h1, h2)
end

function EXMBTheme:invalidateCoverCache(filepath)
    if not filepath then return end
    self.cover_missing[filepath] = nil
    local cache_png = DataStorage:getDataDir() .. "/cache/exmb_covers/" .. simpleHash(filepath) .. ".png"
    pcall(os.remove, cache_png)
    for k, img in pairs(self.cover_cache) do
        if k:sub(1, #filepath + 1) == (filepath .. "@") then
            pcall(img.free, img)
            self.cover_cache[k] = nil
        end
    end
end

function EXMBTheme:getCoverThumbWidget(filepath, cw, ch)
    if not filepath or filepath == "" or self.cover_missing[filepath] then
        return nil
    end
    local key = string.format("%s@%dx%d", filepath, cw, ch)
    if self.cover_cache[key] then
        return self.cover_cache[key]
    end

    local cache_dir = DataStorage:getDataDir() .. "/cache/exmb_covers"
    util.makePath(cache_dir)
    local cache_png = cache_dir .. "/" .. simpleHash(filepath) .. ".png"

    if not util.fileExists(cache_png) then
        local ok_open, doc = pcall(DocumentRegistry.openDocument, DocumentRegistry, filepath)
        local extracted = false
        if ok_open and doc then
            if doc.getCoverPageImage then
                local ok_c, cover_bb = pcall(doc.getCoverPageImage, doc)
                if ok_c and cover_bb then
                    -- Mantener relación de aspecto real de cada portada al generar la miniatura
                    local ow, oh = cover_bb:getWidth(), cover_bb:getHeight()
                    local sc = math.min(180 / math.max(1, ow), 240 / math.max(1, oh), 1)
                    local tw = math.max(16, math.floor(ow * sc + 0.5))
                    local th = math.max(16, math.floor(oh * sc + 0.5))
                    local ok_s, scaled = pcall(RenderImage.scaleBlitBuffer, RenderImage, cover_bb, tw, th, true)
                    local target_bb = (ok_s and scaled) or cover_bb
                    local ok_w = pcall(target_bb.writeToFile, target_bb, cache_png, "png", nil, true)
                    if ok_w and util.fileExists(cache_png) then
                        extracted = true
                    end
                    pcall(target_bb.free, target_bb)
                end
            end
            pcall(doc.close, doc)
        end
        if not extracted then
            self.cover_missing[filepath] = true
            return nil
        end
    end

    -- Caché acotada en RAM (máx. 14 carátulas simultáneas, file_do_cache = false)
    if #self.cover_order >= 14 then
        local oldest = table.remove(self.cover_order, 1)
        if oldest and self.cover_cache[oldest] then
            pcall(self.cover_cache[oldest].free, self.cover_cache[oldest])
            self.cover_cache[oldest] = nil
        end
    end

    local widget = ImageWidget:new{
        file = cache_png,
        file_do_cache = false,
        width = cw,
        height = ch,
        scale_factor = 0,
        alpha = false,
        is_icon = true,
    }
    self.cover_cache[key] = widget
    table.insert(self.cover_order, key)
    return widget
end

-- Pinta una carátula estilo ICON0 del menú de juegos de PSP adaptando sombra y borde al tamaño REAL de la portada
function EXMBTheme:paintBookCoverCard(bb, center_x, center_y, cw, ch, filepath, is_active)
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self:getColors()
    local rw, rh = cw, ch

    local img = self:getCoverThumbWidget(filepath, cw, ch)
    if img then
        local ok_sz, sz = pcall(img.getSize, img)
        if ok_sz and sz and sz.w > 0 and sz.h > 0 then
            rw, rh = sz.w, sz.h
        end
    end

    local bx = math.floor(center_x - rw / 2)
    local by = math.floor(center_y - rh / 2)

    -- 1. Sombra Gaussiana prerenderizada ajustada al tamaño exacto de la portada
    self:paintCoverShadow(bb, bx, by, rw, rh)

    -- 2. Portada real (o tarjeta con icono sub_book si no tiene portada)
    if img then
        pcall(img.paintTo, img, bb, bx, by)
    else
        local card_bg = self:isPaper() and Blitbuffer.COLOR_GRAY_E or Blitbuffer.COLOR_GRAY_2
        bb:paintRect(bx, by, rw, rh, card_bg)
        self:paintIcon(bb, center_x, center_y, math.floor(rw * 0.68), "sub_book", is_active)
    end

    -- 3. Marco característico ajustado exactamente al borde de la portada
    local border_w = is_active and math.max(2, s(2)) or math.max(1, s(1))
    local border_col = is_active and c.fg or c.sep
    bb:paintBorder(bx, by, rw, rh, border_w, border_col, 0)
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

function EXMBTheme:paintBattery(bb, bx, by, batt, is_charging)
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

    -- Rayo prerenderizado junto al borne izquierdo cuando el Kindle está cargando
    if is_charging then
        local bsz = s(18)
        local bfname = self:isPaper() and "bolt_paper.png" or "bolt_psp.png"
        local bimg = self:_getImage(self.assets_dir .. "/ui/" .. bfname, bsz, bsz, true, true, nil)
        if bimg then
            pcall(bimg.paintTo, bimg, bb, bx - s(4) - bsz, by + math.floor((bh - bsz) / 2))
        end
    end
end

function EXMBTheme:paintStatusClock(bb, x, y, w, container_h, custom_y)
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self:getColors()
    local f = self:getFonts(w, Screen:getHeight())
    local batt = 100
    local is_charging = false
    if Device:hasBattery() then
        local powerd = Device:getPowerDevice()
        if powerd then
            if powerd.getCapacity then
                local ok, v = pcall(powerd.getCapacity, powerd)
                if ok and v then batt = v end
            end
            if powerd.isCharging then
                local ok_c, chg = pcall(powerd.isCharging, powerd)
                if ok_c and chg then is_charging = true end
            end
        end
    end

    local has_batt = Device:hasBattery()
    local status_str = os.date("%d/%m %H:%M")
    local stat_w = RenderText:sizeUtf8Text(0, w, f.stat, status_str, true).x
    local batt_w = has_batt and s(38) or 0
    local bolt_extra = (has_batt and is_charging) and s(20) or 0
    -- Porcentaje de batería junto al icono (misma fuente/color que el reloj, separación mínima)
    local pct_str = has_batt and string.format("%d%%", math.max(0, math.min(100, math.floor(batt + 0.5)))) or ""
    local pct_w = has_batt and RenderText:sizeUtf8Text(0, w, f.stat, pct_str, true).x or 0
    local pct_gap = has_batt and s(6) or 0
    local margin_r = math.floor(w * 0.022)
    local stat_y = custom_y
        or (container_h and (y + math.floor(container_h * 0.68)))
        or (y + math.max(s(32), math.floor(Screen:getHeight() * 0.06)))

    local right_x = x + w - margin_r
    self:paintText(bb, right_x - pct_w - pct_gap - stat_w - batt_w - bolt_extra - (has_batt and s(8) or 0), stat_y, f.stat, status_str, c.fg, nil, c.shadow)
    if has_batt then
        self:paintBattery(bb, right_x - pct_w - pct_gap - batt_w + s(4), stat_y - s(16), batt, is_charging)
        self:paintText(bb, right_x - pct_w, stat_y, f.stat, pct_str, c.fg, nil, c.shadow)
    end

    return {
        x1 = x + w - math.max(stat_w + batt_w + bolt_extra + pct_w + pct_gap + s(32), s(185)) - margin_r,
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
