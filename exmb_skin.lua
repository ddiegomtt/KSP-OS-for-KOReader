local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local DocSettings = require("docsettings")
local DocumentRegistry = require("document/documentregistry")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local ImageWidget = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local Notification = require("ui/widget/notification")
local RenderText = require("ui/rendertext")
local Screen = Device.screen
local UIManager = require("ui/uimanager")
local util = require("util")

local EXMBTheme = require("exmb_theme")
local Library = require("exmb_library")
local Dialogs = require("exmb_dialogs")
local ReaderUI_PSP = require("exmb_reader_ui")

local ok_im, InfoMessage = pcall(require, "ui/widget/infomessage")
if not ok_im then InfoMessage = nil end

local ok_cb, ConfirmBox = pcall(require, "ui/widget/confirmbox")
if not ok_cb then ConfirmBox = nil end

local ok_bd, ButtonDialog = pcall(require, "ui/widget/buttondialog")
if not ok_bd then ButtonDialog = nil end

local ok_ss, Screensaver = pcall(require, "ui/screensaver")
if not ok_ss then Screensaver = nil end

local ok_rm, ReaderMenu = pcall(require, "apps/reader/modules/readermenu")
if not ok_rm then ReaderMenu = nil end

local ok_rc, ReaderConfig = pcall(require, "apps/reader/modules/readerconfig")
if not ok_rc then ReaderConfig = nil end

local ok_rs, ReaderStatus = pcall(require, "apps/reader/modules/readerstatus")

local EXMBSkin = {}
EXMBSkin.SKIN_NOTIF_KEY = "exmb_skin_notifications"
EXMBSkin.SKIN_SLEEP_KEY = "kspos_screensaver_enabled"
EXMBSkin.SLEEP_BOOK_KEY = "kspos_sleep_book"
EXMBSkin.SKIN_READER_KEY = "kspos_reader_skin_enabled"

------------------------------------------------------------------------
-- 1. PSPReaderPanel (Ref Sony 06/08 Control Panel · Pantallas #05/#06/#07/#23)
-- Panel translúcido prerenderizado sobre cualquier libro o manga abierto
------------------------------------------------------------------------
local PSPReaderPanel = InputContainer:extend{
    plugin_path = nil,
    ui = nil,
    theme_id = nil,
    onOpenHome = nil,
}

function PSPReaderPanel:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.theme = EXMBTheme:new(self.plugin_path, self.theme_id)
    self.active_tab = 1
    self.hits = {}

    self.actions = {
        {
            icon = "ic_toc",
            label = "Índice y Capítulos",
            cb = function()
                UIManager:close(self)
                if self.ui then self.ui:handleEvent(Event:new("ShowToc")) end
            end,
        },
        {
            icon = "ic_font",
            label = "Ajustes de Página / Manga",
            cb = function()
                UIManager:close(self)
                if self.ui then self.ui:handleEvent(Event:new("ShowConfigMenu")) end
            end,
        },
        {
            icon = "ic_search",
            label = "Buscar en libro",
            cb = function()
                UIManager:close(self)
                if self.ui then self.ui:handleEvent(Event:new("ShowFulltextSearchInput")) end
            end,
        },
        {
            icon = "ic_rotate",
            label = "Rotar pantalla",
            cb = function()
                UIManager:close(self)
                UIManager:broadcastEvent(Event:new("SwapRotation"))
            end,
        },
        {
            icon = "ic_tone",
            label = Device:hasFrontlight() and "Brillo y calidez PSP" or "Contraste del tema",
            cb = function()
                UIManager:close(self)
                UIManager:show(Dialogs.PSPFrontlightView:new{
                    plugin_path = self.plugin_path,
                    theme_id = self.theme.theme,
                })
            end,
        },
        {
            icon = "ic_info",
            label = "Ficha del libro",
            cb = function()
                local fp = self.ui and self.ui.document and self.ui.document.file
                UIManager:close(self)
                if fp then
                    UIManager:show(Dialogs.PSPBookInfoView:new{
                        plugin_path = self.plugin_path,
                        filepath = fp,
                        theme_id = self.theme.theme,
                    })
                end
            end,
        },
        {
            icon = "sub_back",
            label = "Inicio KSP OS",
            cb = function()
                UIManager:close(self)
                if self.onOpenHome then self.onOpenHome() end
            end,
        },
    }

    self.quick_links = {
        {
            label = "Marcador",
            cb = function()
                UIManager:close(self)
                if self.ui then self.ui:handleEvent(Event:new("ToggleBookmark")) end
            end,
        },
        {
            label = "Modo Noche",
            cb = function()
                UIManager:close(self)
                UIManager:broadcastEvent(Event:new("ToggleNightMode"))
                UIManager:setDirty("all", "full")
            end,
        },
        {
            label = "Menú KOReader",
            cb = function()
                UIManager:close(self)
                if self.ui then self.ui:handleEvent(Event:new("ShowMenu")) end
            end,
        },
        {
            label = "Refresco",
            cb = function()
                UIManager:close(self)
                UIManager:setDirty("all", "full")
            end,
        },
    }

    self.ges_events = {
        Tap   = { GestureRange:new{ ges = "tap",   range = self.dimen } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
    end
end

function PSPReaderPanel:onClose()
    UIManager:close(self)
    return true
end

function PSPReaderPanel:onCloseWidget()
    if self.theme then self.theme:free() end
    UIManager:setDirty("all", "ui")
end

function PSPReaderPanel:getDocInfo()
    local title = "Leyendo"
    local cur_p, tot_p = 1, 1
    if self.ui and self.ui.document then
        local fp = self.ui.document.file or ""
        local _, fn = util.splitFilePathName(fp)
        title = (fn and fn:gsub("%.[^%.]+$", "")) or title
        local ok_p, props = pcall(self.ui.document.getProps, self.ui.document)
        if ok_p and type(props) == "table" and props.title and props.title ~= "" then
            title = props.title
        end
        if self.ui.document.getPageCount then
            local ok_t, pc = pcall(self.ui.document.getPageCount, self.ui.document)
            if ok_t and pc and pc > 0 then tot_p = pc end
        end
        if self.ui.view and self.ui.view.state and self.ui.view.state.page then
            cur_p = self.ui.view.state.page
        elseif self.ui.document.getCurrentPage then
            local ok_c, cp = pcall(self.ui.document.getCurrentPage, self.ui.document)
            if ok_c and cp then cur_p = cp end
        end
    end
    local ratio = (tot_p > 0) and math.max(0, math.min(1, cur_p / tot_p)) or 0
    return title, cur_p, tot_p, ratio
end

function PSPReaderPanel:paintTo(bb, x, y)
    local w, h = self.dimen.w, self.dimen.h
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self.theme:getColors()
    local f = self.theme:getFonts(w, h)
    local title, cur_p, tot_p, ratio = self:getDocInfo()
    self.hits = {}

    -- 1. Franja superior translúcida prerenderizada (Ref captura 06/08)
    local right_hdr = string.format("(%d/%d)   %s", cur_p, tot_p, os.date("%H:%M"))
    local top_h = self.theme:paintTopStrip(bb, x, y, w, title, right_hdr)

    -- 2. Scrim translúcido inferior prerenderizado (fade suave sin bordes duros)
    local scrim_h = s(228)
    local scrim_y = y + h - scrim_h
    self.scrim_y = scrim_y
    self.top_h = top_h
    self.theme:paintBottomScrim(bb, x, scrim_y, w, scrim_h)

    -- 3. Fila de iconos flotantes Studio PNG con halo radial prerenderizado en el activo
    local pad_x = s(28)
    local step = (w - pad_x * 2) / #self.actions
    local icon_y = scrim_y + s(74)
    for i, act in ipairs(self.actions) do
        local cx = x + pad_x + (i - 0.5) * step
        local is_act = (i == self.active_tab)
        if is_act then
            self.theme:paintFocusGlow(bb, cx, icon_y, s(74))
        end
        self.theme:paintIcon(bb, cx, icon_y, is_act and s(42) or s(34), act.icon, is_act)
        table.insert(self.hits, {
            x1 = cx - step / 2,
            y1 = scrim_y + s(24),
            x2 = cx + step / 2,
            y2 = icon_y + s(40),
            cb = function()
                if self.active_tab == i then
                    act.cb()
                else
                    self.active_tab = i
                    -- "all": la franja y el scrim son translúcidos, hay que repintar la página debajo
                    UIManager:setDirty("all", "ui")
                end
            end,
        })
    end

    -- Etiqueta del icono activo centrada debajo (igual que captura 06 PSP!)
    local active_lbl = self.actions[self.active_tab] and self.actions[self.active_tab].label or ""
    local lw = RenderText:sizeUtf8Text(0, w, f.cat, active_lbl, true).x
    local ly = icon_y + s(46)
    self.theme:paintText(bb, x + math.floor((w - lw) / 2), ly, f.cat, active_lbl, c.fg, w - s(40), c.shadow)
    bb:paintRect(x + math.floor((w - lw) / 2), ly + s(7), lw, math.max(2, s(1.8)), c.line)
    table.insert(self.hits, {
        x1 = x + s(40), y1 = icon_y + s(26), x2 = x + w - s(40), y2 = ly + s(16),
        cb = function()
            if self.actions[self.active_tab] then
                self.actions[self.active_tab].cb()
            end
        end,
    })

    -- 4. Fila de accesos rápidos ligeros sin cajas
    local qy = scrim_y + s(166)
    local qstep = math.floor((w - pad_x * 2) / #self.quick_links)
    for i, q in ipairs(self.quick_links) do
        local qx = x + pad_x + (i - 1) * qstep
        local qlw = RenderText:sizeUtf8Text(0, qstep, f.sub, q.label, true).x
        self.theme:paintText(bb, qx + math.floor((qstep - qlw) / 2), qy, f.sub, q.label, c.sub, qstep, c.shadow)
        table.insert(self.hits, {
            x1 = qx, y1 = qy - s(24), x2 = qx + qstep, y2 = qy + s(18),
            cb = q.cb,
        })
    end

    -- 5. Barra fina de progreso estilo reproductor PSP
    local pstr = string.format("%d%%  ·  %d / %d", math.floor(ratio * 100 + 0.5), cur_p, tot_p)
    local pw_txt = RenderText:sizeUtf8Text(0, w, f.small, pstr, true).x
    local py = y + h - s(22)
    self.theme:paintThinProgress(bb, x + pad_x, py - s(5), w - pad_x * 2 - pw_txt - s(18), math.max(4, s(5)), ratio)
    self.theme:paintText(bb, x + w - pad_x - pw_txt, py + s(2), f.small, pstr, c.fg, nil, c.shadow)
end

function PSPReaderPanel:onTap(arg, ges)
    local tx, ty = ges.pos.x, ges.pos.y
    -- Tocar la zona libre central de la página cierra el HUD al instante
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

function PSPReaderPanel:onSwipe(arg, ges)
    if ges.direction == "south" or ges.direction == "east" then
        UIManager:close(self)
        return true
    end
    return false
end

EXMBSkin.PSPReaderPanel = PSPReaderPanel

------------------------------------------------------------------------
-- 2. Skin Global no destructivo para Notification (Ref captura 06 · #15)
-- Reemplaza el recuadro por la franja superior translúcida prerenderizada PSP
------------------------------------------------------------------------
local orig_notif_paintTo = nil
local orig_info_show = nil
local orig_info_paintTo = nil
local orig_cb_init = nil
local orig_cb_paintTo = nil
local orig_cb_tap = nil
local orig_bd_init = nil
local orig_bd_paintTo = nil
local orig_bd_setTitle = nil
local orig_bd_tap = nil
local orig_ss_setup = nil
local orig_ss_expects_portrait = nil
local orig_reader_menu_show = nil
local orig_reader_config_show = nil
local orig_end_of_book = nil
local close_hooked = false
local skin_theme = nil
local skin_plugin_path = nil

local function getSkinTheme()
    local saved_theme = EXMBTheme.getSavedTheme()
    if not skin_theme then
        skin_theme = EXMBTheme:new(skin_plugin_path, saved_theme)
        skin_theme:free() -- no cuenta como vista abierta; sus imágenes se sueltan al cerrar el aviso
    else
        skin_theme:setTheme(saved_theme)
    end
    return skin_theme
end

local function pickPSPNoticeIcon(text_str)
    local low = tostring(text_str or ""):lower()
    if low:find("usb", 1, true) or low:find("mtp", 1, true) or low:find("cable", 1, true)
        or low:find("transfer", 1, true) or low:find("comput", 1, true) or low:find("ordenador", 1, true) then
        return "cat_usb"
    elseif low:find("wi%-fi") or low:find("wifi", 1, true) or low:find("red", 1, true)
        or low:find("network", 1, true) or low:find("github", 1, true) or low:find("opds", 1, true)
        or low:find("calibre", 1, true) or low:find("ssh", 1, true) or low:find("nube", 1, true) then
        return "cat_network"
    elseif low:find("abriendo", 1, true) or low:find("opening", 1, true) or low:find("libro", 1, true)
        or low:find("book", 1, true) or low:find("manga", 1, true) or low:find("documento", 1, true) then
        return "cat_reading"
    end
    return "ic_info"
end

local function wrapNoticeLines(text_str, face, max_w, max_lines)
    local lines = {}
    local raw = tostring(text_str or ""):gsub("\r", "")
    for para in (raw .. "\n"):gmatch("(.-)\n") do
        local trimmed = para:gsub("^%s+", ""):gsub("%s+$", "")
        if trimmed == "" then
            if #lines > 0 and #lines < max_lines then
                table.insert(lines, "")
            end
        else
            local cur = ""
            for word in trimmed:gmatch("%S+") do
                local cand = (cur == "") and word or (cur .. " " .. word)
                if RenderText:sizeUtf8Text(0, max_w + 40, face, cand, true).x <= max_w then
                    cur = cand
                else
                    if cur ~= "" then
                        table.insert(lines, cur)
                        if #lines >= max_lines then return lines end
                    end
                    cur = word
                end
            end
            if cur ~= "" and #lines < max_lines then
                table.insert(lines, cur)
            end
        end
        if #lines >= max_lines then break end
    end
    if #lines == 0 then table.insert(lines, "") end
    return lines
end

local function paintPSPGlassBand(bb, theme, x, band_y, w, band_h)
    local s = function(px) return Screen:scaleBySize(px) end
    local c = theme:getColors()
    local tone = theme:getTone()
    local sh_h = s(10)
    local fill = (tone == "paper") and Blitbuffer.COLOR_GRAY_E
        or ((tone == "silver") and Blitbuffer.COLOR_GRAY_4 or Blitbuffer.COLOR_GRAY_1)
    local sh_col = (tone == "paper") and Blitbuffer.COLOR_GRAY_B or Blitbuffer.COLOR_BLACK

    -- Sombra superior e inferior sutil + banda cristal PSP + hilos luminosos arriba y abajo
    bb:paintRect(x, band_y - sh_h, w, sh_h, sh_col)
    bb:paintRect(x, band_y + band_h, w, sh_h, sh_col)
    bb:paintRect(x, band_y, w, band_h, fill)
    local ln_h = math.max(2, s(2))
    bb:paintRect(x, band_y, w, ln_h, c.line)
    bb:paintRect(x, band_y + band_h - ln_h, w, ln_h, c.line)
    return Geom:new{ x = x, y = band_y - sh_h, w = w, h = band_h + sh_h * 2 }
end

local function canSkinInfoMessage(im)
    if not im or not EXMBSkin.isNotificationSkinEnabled() or not skin_plugin_path then return false end
    if im.height or im.image then return false end
    local txt = tostring(im.text or "")
    if #txt > 420 then return false end
    return true
end

local function computeInfoBandMetrics(im)
    local theme = getSkinTheme()
    local w, h = Screen:getWidth(), Screen:getHeight()
    local s = function(px) return Screen:scaleBySize(px) end
    local f = theme:getFonts(w, h)
    local pad_x = s(36)
    local icon_sz = s(46)
    local text_x = pad_x + icon_sz + s(24)
    local max_tw = math.max(s(120), w - text_x - pad_x)
    local lines = wrapNoticeLines(im.text, f.item, max_tw, 8)
    local line_h = s(30)
    local show_hint = (im.dismissable ~= false) and (not im.timeout)
    local content_h = math.max(icon_sz, #lines * line_h) + (show_hint and s(28) or 0)
    local band_h = math.max(s(112), content_h + s(56))
    local band_y = math.floor((h - band_h) / 2)
    return theme, w, h, band_y, band_h, lines, line_h, text_x, max_tw, pad_x, icon_sz, show_hint
end

local function canSkinConfirmBox(cb)
    if not cb or not EXMBSkin.isNotificationSkinEnabled() or not skin_plugin_path then return false end
    if cb._added_widgets or cb.other_buttons then return false end
    if not Device:isTouchDevice() then return false end -- los botones PSP solo son táctiles
    local txt = tostring(cb.text or "")
    if #txt > 480 then return false end
    return true
end

local function canSkinButtonDialog(bd)
    if not bd or not EXMBSkin.isNotificationSkinEnabled() or not skin_plugin_path then return false end
    if bd._added_widgets or not bd.title or bd.title == "" then return false end
    if not Device:isTouchDevice() then return false end
    if type(bd.buttons) ~= "table" or #bd.buttons ~= 1 then return false end
    if type(bd.buttons[1]) ~= "table" or #bd.buttons[1] < 1 or #bd.buttons[1] > 2 then return false end
    return true
end

-- Los menús PSP del lector solo son táctiles: sin pantalla táctil se dejan los nativos
local function canSkinReader()
    return EXMBSkin.isReaderSkinEnabled() and skin_plugin_path and Device:isTouchDevice()
end

local function stopHighlightIndicator(ui)
    if ui and ui.highlight and ui.highlight.onStopHighlightIndicator then
        pcall(ui.highlight.onStopHighlightIndicator, ui.highlight, true)
    end
end

local function isUSBMTPDialog(bd)
    local low = tostring(bd.title or ""):lower()
    if low:find("usb", 1, true) or low:find("mtp", 1, true) or low:find("computer", 1, true)
        or low:find("computadora", 1, true) or low:find("ordenador", 1, true) or low:find("transfer", 1, true) then
        return true
    end
    for _, b in ipairs((bd.buttons and bd.buttons[1]) or {}) do
        local bt = tostring(b.text or ""):lower()
        if bt:find("transfer", 1, true) or bt:find("usb", 1, true) or bt:find("mtp", 1, true) then
            return true
        end
    end
    return false
end

function EXMBSkin.isMyShellDominant()
    if not G_reader_settings then return true end
    if G_reader_settings:isTrue("kspos_shell_active") then return true end
    if G_reader_settings:isTrue("kshos_shell_active") then return false end
    return true
end

function EXMBSkin.isNotificationSkinEnabled()
    if not G_reader_settings then return true end
    if not EXMBSkin.isMyShellDominant() then return false end
    local v = G_reader_settings:readSetting(EXMBSkin.SKIN_NOTIF_KEY)
    if v == nil then return true end
    return v == true
end

function EXMBSkin.isScreensaverEnabled()
    if not G_reader_settings then return true end
    if not EXMBSkin.isMyShellDominant() then return false end
    local v = G_reader_settings:readSetting(EXMBSkin.SKIN_SLEEP_KEY)
    if v == nil then return true end
    return v == true
end

function EXMBSkin.isReaderSkinEnabled()
    if not G_reader_settings then return true end
    if not EXMBSkin.isMyShellDominant() then return false end
    local v = G_reader_settings:readSetting(EXMBSkin.SKIN_READER_KEY)
    if v == nil then return true end
    return v == true
end

-- Las versiones <= 2.0.2 sobrescribían el salvapantallas del usuario con nuestra imagen, que seguía
-- saliendo al desactivar el reposo KSP OS. El hook de Screensaver.setup basta: se deshace esa huella.
function EXMBSkin.releaseSleepSettings()
    local img = G_reader_settings:readSetting("screensaver_document_cover")
    if type(img) == "string" and img:find("/assets/screensaver/sleep_", 1, true) then
        G_reader_settings:delSetting("screensaver_document_cover")
        if G_reader_settings:readSetting("screensaver_type") == "document_cover" then
            G_reader_settings:delSetting("screensaver_type")
        end
    end
end

function EXMBSkin.getSleepScreenFile()
    if not skin_plugin_path then return nil end
    local orient = (Screen:getWidth() > Screen:getHeight()) and "landscape" or "portrait"
    local th = EXMBTheme.getSavedTheme()
    local f = skin_plugin_path .. "/assets/screensaver/sleep_" .. th .. "_" .. orient .. ".png"
    if util.fileExists(f) then return f end
    local fallback = skin_plugin_path .. "/assets/screensaver/sleep_classic_" .. orient .. ".png"
    if util.fileExists(fallback) then return fallback end
    return nil
end

-- Reposo con la lectura actual sobre la onda. Devuelve nil si no hay libro o su portada.
function EXMBSkin.composeSleepBook(ui)
    if not G_reader_settings:nilOrTrue(EXMBSkin.SLEEP_BOOK_KEY) then return nil end
    local doc = ui.document
    local file = doc and doc.file or G_reader_settings:readSetting("lastfile")
    if not file or not util.fileExists(file) or DocumentRegistry:isImageFile(file) then return nil end
    local ds = doc and ui.doc_settings
    if not ds then
        if not DocSettings:hasSidecarFile(file) then return nil end
        ds = DocSettings:open(file)
    end
    if ds:isTrue("exclude_screensaver") then return nil end -- respeta la exclusión de KOReader
    local cover_bb = ui.bookinfo and ui.bookinfo:getCoverImage(doc, file)
    if not doc then EXMBTheme.dropRenderedPages() end
    if not cover_bb then return nil end

    local info = Library.getReadingInfo(file)
    local props = ds:readSetting("doc_props") or {}
    local title = props.title or select(2, util.splitFilePathName(file)):gsub("%.[^%.]+$", "")
    local pct, chapter = info.pct or 0, nil
    if doc then
        local page = ui:getCurrentPage()
        pct = page and page / math.max(1, doc:getPageCount()) or pct
        chapter = page and ui.toc and ui.toc:getTocTitleByPage(page)
    end

    local w, h = Screen:getWidth(), Screen:getHeight()
    local s = function(px) return Screen:scaleBySize(px) end
    local theme = getSkinTheme()
    local c, f = theme:getColors(), theme:getFonts(w, h)
    local is_l = w > h
    local bb = Blitbuffer.new(w, h, Screen.bb:getType())
    local img = ImageWidget:new{
        image = cover_bb,
        image_disposable = true,
        width = math.floor(w * (is_l and 0.30 or 0.56)),
        height = math.floor(h * (is_l and 0.66 or 0.50)),
        scale_factor = 0,
        is_icon = true,
    }
    theme:paintWave(bb, 0, 0, w, h)
    theme:paintKSPLogoTopLeft(bb, 0, 0, w)
    local ok, bx, by, cw, ch = theme:paintCoverImage(bb, math.floor(w * (is_l and 0.25 or 0.5)), math.floor(h * (is_l and 0.52 or 0.42)), img)
    if ok then bb:paintBorder(bx, by, cw, ch, math.max(2, s(2)), c.fg, 0) end
    img:free()

    local tw = math.floor(w * (is_l and 0.44 or 0.76))
    local tx = is_l and math.floor(w * 0.48) or math.floor((w - tw) / 2)
    local ty = is_l and math.floor(h * 0.42) or math.floor(h * 0.75)
    theme:paintText(bb, tx, ty, f.title, title, c.fg, tw, c.shadow)
    bb:paintRect(tx, ty + s(12), tw, math.max(2, s(2)), c.line)
    local line = chapter and chapter ~= "" and chapter or props.authors
    if line then theme:paintText(bb, tx, ty + s(40), f.sub, line, c.sub, tw, c.shadow) end
    theme:paintThinProgress(bb, tx, ty + s(60), tw, math.max(4, s(5)), pct)
    local progress = string.format("Leído %d%%", math.floor(pct * 100 + 0.5))
    if info.left then progress = progress .. "  ·  Quedan ~ " .. Library.formatDuration(info.left) end
    theme:paintText(bb, tx, ty + s(92), f.cat, progress, c.fg, tw, c.shadow)
    theme:applyContrast(bb)
    theme:releaseIfIdle()
    return bb
end

------------------------------------------------------------------------
-- Volver del libro al inicio de KSP OS SIN cerrar KOReader
-- (ReaderUI:onClose() a secas deja la pila de ventanas vacía y KOReader se cierra;
--  hay que reabrir el FileManager igual que el botón nativo de KOReader)
------------------------------------------------------------------------
local kspos_home_requested = false
local orig_uimanager_quit = nil

function EXMBSkin.consumeHomeRequest()
    local r = kspos_home_requested
    kspos_home_requested = false
    return r
end

function EXMBSkin.goHomeFromReader(ui)
    kspos_home_requested = true
    if G_reader_settings then
        G_reader_settings:saveSetting("kspos_shell_active", true)
    end
    UIManager:nextTick(function()
        if not ui then return end
        local file = ui.document and ui.document.file
        if ui.menu and ui.menu.menu_container then
            pcall(UIManager.close, UIManager, ui.menu.menu_container)
            ui.menu.menu_container = nil
        end
        pcall(ui.handleEvent, ui, Event:new("CloseConfigMenu"))
        if ui.onClose then ui:onClose() end
        local ok_fm = false
        if type(ui.showFileManager) == "function" then
            ok_fm = pcall(ui.showFileManager, ui, file)
        end
        if not ok_fm then
            local ok_req, FileManager = pcall(require, "apps/filemanager/filemanager")
            if ok_req and FileManager and FileManager.showFiles then
                local dir = file and file:match("(.*)/") or nil
                pcall(FileManager.showFiles, FileManager, dir, file)
            end
        end
    end)
end

function EXMBSkin.install(plugin_path)
    skin_plugin_path = plugin_path

    -- Restaurar la barra de estado de Kindle (si la ocultamos nosotros) al cerrar KOReader
    if not orig_uimanager_quit and type(UIManager.quit) == "function" then
        orig_uimanager_quit = UIManager.quit
        UIManager.quit = function(...)
            pcall(EXMBTheme.restoreKindleStatusBar)
            return orig_uimanager_quit(...)
        end
    end

    -- A. Hook reversible para Notification (barra superior translúcida PSP)
    if not orig_notif_paintTo and type(Notification.paintTo) == "function" then
        orig_notif_paintTo = Notification.paintTo
        Notification.paintTo = function(self, bb, x, y)
            if not EXMBSkin.isNotificationSkinEnabled() or not skin_plugin_path then
                return orig_notif_paintTo(self, bb, x, y)
            end
            local ok = pcall(function()
                local theme = getSkinTheme()
                local w = Screen:getWidth()
                -- Varios avisos a la vez: cada uno en su franja, no todos en y = 0
                local bar_h = Screen:scaleBySize(46)
                local by = ((self._shown_idx or 1) - 1) * bar_h
                theme:paintTopStrip(bb, 0, by, w, tostring(self.text or ""), nil)
                if self.frame then
                    self.frame.dimen = Geom:new{ x = 0, y = by, w = w, h = bar_h + Screen:scaleBySize(12) }
                end
            end)
            if not ok then
                return orig_notif_paintTo(self, bb, x, y)
            end
        end
    end

    -- Al cerrar el último aviso sin vistas KSP OS abiertas (p. ej. leyendo) se liberan sus imágenes
    if not close_hooked then
        close_hooked = true
        for _, cls in pairs({ n = Notification, i = InfoMessage, c = ConfirmBox, b = ButtonDialog }) do
            local orig_close = cls.onCloseWidget
            cls.onCloseWidget = function(self)
                if skin_theme then skin_theme:releaseIfIdle() end
                if orig_close then return orig_close(self) end
            end
        end
    end

    -- A2. Hook reversible para InfoMessage ("Abriendo el libro...", avisos MTP/cable USB, avisos KOReader)
    if InfoMessage and not orig_info_paintTo and type(InfoMessage.paintTo) == "function" then
        orig_info_show = InfoMessage.onShow
        orig_info_paintTo = InfoMessage.paintTo

        InfoMessage.onShow = function(self)
            if canSkinInfoMessage(self) and self.movable then
                pcall(function()
                    local _, w, _, band_y, band_h = computeInfoBandMetrics(self)
                    local sh = Screen:scaleBySize(10)
                    self.movable.dimen = Geom:new{ x = 0, y = band_y - sh, w = w, h = band_h + sh * 2 }
                end)
            end
            return orig_info_show(self)
        end

        InfoMessage.paintTo = function(self, bb, x, y)
            if self.invisible then return end
            if not canSkinInfoMessage(self) then
                return orig_info_paintTo(self, bb, x, y)
            end
            local ok = pcall(function()
                local theme, w, h, band_y, band_h, lines, line_h, text_x, max_tw, pad_x, icon_sz, show_hint = computeInfoBandMetrics(self)
                local s = function(px) return Screen:scaleBySize(px) end
                local c = theme:getColors()
                local f = theme:getFonts(w, h)

                local dirty_rect = paintPSPGlassBand(bb, theme, 0, band_y, w, band_h)
                if self.movable then self.movable.dimen = dirty_rect end

                -- Icono Studio PNG inteligente según el mensaje (USB, Red, Leyendo, Info)
                local icon_name = pickPSPNoticeIcon(self.text)
                local ic_cx = pad_x + math.floor(icon_sz / 2)
                local ic_cy = band_y + math.floor(band_h / 2) - (show_hint and s(8) or 0)
                theme:paintIcon(bb, ic_cx, ic_cy, icon_sz, icon_name, true)

                -- Texto centrado verticalmente
                local text_block_h = #lines * line_h
                local ty = band_y + math.floor((band_h - text_block_h - (show_hint and s(20) or 0)) / 2) + s(21)
                for i, ln in ipairs(lines) do
                    if ln ~= "" then
                        theme:paintText(bb, text_x, ty + (i - 1) * line_h, f.item, ln, c.fg, max_tw, c.shadow)
                    end
                end

                if show_hint then
                    local hint = "✕ Tocar para continuar"
                    local hw = RenderText:sizeUtf8Text(0, w, f.small, hint, true).x
                    theme:paintText(bb, math.floor((w - hw) / 2), band_y + band_h - s(14), f.small, hint, c.dim, w - s(40), c.shadow)
                end
            end)
            if not ok then
                return orig_info_paintTo(self, bb, x, y)
            end
        end
    end

    -- A3. Hook reversible para ConfirmBox (diálogos Sí/No de KOReader, reiniciar MTP, salir, etc.)
    if ConfirmBox and not orig_cb_init and type(ConfirmBox.init) == "function" then
        orig_cb_init = ConfirmBox.init
        orig_cb_paintTo = ConfirmBox.paintTo or InputContainer.paintTo
        orig_cb_tap = ConfirmBox.onTapClose

        ConfirmBox.init = function(self)
            orig_cb_init(self)
            if canSkinConfirmBox(self) then
                self._ksp_skinned = true
                self._ksp_hits = {}
                -- Evita que botones internos ocultos intercepten los toques del estilo PSP
                if self[1] and self[1].free then self[1]:free() end
                self[1] = nil
                local w, h = Screen:getWidth(), Screen:getHeight()
                self.movable = { dimen = Geom:new{ x = 0, y = 0, w = w, h = h } }
                self.ges_events.TapClose = {
                    GestureRange:new{
                        ges = "tap",
                        range = Geom:new{ x = 0, y = 0, w = w, h = h },
                    },
                }
            else
                self._ksp_skinned = false
            end
        end

        ConfirmBox.paintTo = function(self, bb, x, y)
            if not self._ksp_skinned then
                return orig_cb_paintTo(self, bb, x, y)
            end
            local ok = pcall(function()
                local theme = getSkinTheme()
                local w, h = Screen:getWidth(), Screen:getHeight()
                local s = function(px) return Screen:scaleBySize(px) end
                local c = theme:getColors()
                local f = theme:getFonts(w, h)

                local pad_x = s(36)
                local icon_sz = s(46)
                local text_x = pad_x + icon_sz + s(24)
                local max_tw = math.max(s(140), w - text_x - pad_x)
                local lines = wrapNoticeLines(self.text, f.item, max_tw, 8)
                local line_h = s(30)
                local btn_area_h = s(76)
                local body_h = math.max(icon_sz, #lines * line_h)
                local band_h = math.max(s(190), body_h + btn_area_h + s(58))
                local band_y = math.floor((h - band_h) / 2)

                local dirty_rect = paintPSPGlassBand(bb, theme, 0, band_y, w, band_h)
                self.movable = { dimen = dirty_rect }
                self._ksp_band = Geom:new{ x = 0, y = band_y, w = w, h = band_h }
                self._ksp_hits = {}

                local icon_name = pickPSPNoticeIcon(self.text)
                theme:paintIcon(bb, pad_x + math.floor(icon_sz / 2), band_y + s(28) + math.floor(body_h / 2), icon_sz, icon_name, true)

                local ty = band_y + s(46)
                for i, ln in ipairs(lines) do
                    if ln ~= "" then
                        theme:paintText(bb, text_x, ty + (i - 1) * line_h, f.item, ln, c.fg, max_tw, c.shadow)
                    end
                end

                local sep_y = band_y + band_h - btn_area_h
                bb:paintRect(pad_x, sep_y, w - pad_x * 2, 1, c.sep)

                local by = sep_y + s(46)
                local btns = {}
                table.insert(btns, {
                    label = tostring(self.cancel_text or "Cancelar"),
                    primary = false,
                    cb = function()
                        if self.cancel_callback then self.cancel_callback() end
                        UIManager:close(self)
                    end,
                })
                if not self.no_ok_button then
                    table.insert(btns, {
                        label = tostring(self.ok_text or "Aceptar"),
                        primary = true,
                        cb = function()
                            if self.ok_callback then self.ok_callback() end
                            if not self.keep_dialog_open then
                                UIManager:close(self)
                            end
                        end,
                    })
                end

                local col_w = math.floor((w - pad_x * 2) / #btns)
                for i, b in ipairs(btns) do
                    local bx = pad_x + (i - 1) * col_w
                    local lw = RenderText:sizeUtf8Text(0, col_w - s(16), f.title, b.label, true).x
                    local lx = bx + math.floor((col_w - lw) / 2)
                    theme:paintText(bb, lx, by, f.title, b.label, b.primary and c.fg or c.dim, col_w - s(16), c.shadow)
                    if b.primary then
                        bb:paintRect(lx, by + s(8), lw, math.max(2, s(2)), c.line)
                    end
                    table.insert(self._ksp_hits, {
                        x1 = bx, y1 = sep_y, x2 = bx + col_w, y2 = band_y + band_h,
                        cb = b.cb,
                    })
                end
            end)
            if not ok then
                return orig_cb_paintTo(self, bb, x, y)
            end
        end

        ConfirmBox.onTapClose = function(self, arg, ges)
            if not self._ksp_skinned then
                return orig_cb_tap(self, arg, ges)
            end
            local tx, ty = ges.pos.x, ges.pos.y
            for _, hit in ipairs(self._ksp_hits or {}) do
                if tx >= hit.x1 and tx <= hit.x2 and ty >= hit.y1 and ty <= hit.y2 then
                    if hit.cb then hit.cb() end
                    return true
                end
            end
            if self.dismissable and self._ksp_band and ges.pos:notIntersectWith(self._ksp_band) then
                self:onClose()
            end
            return true
        end
    end

    -- A4. Hook reversible para ButtonDialog (pantalla viva de transferencia USB KindleMTP y diálogos cortos)
    if ButtonDialog and not orig_bd_init and type(ButtonDialog.init) == "function" then
        orig_bd_init = ButtonDialog.init
        orig_bd_paintTo = ButtonDialog.paintTo
        orig_bd_setTitle = ButtonDialog.setTitle
        orig_bd_tap = ButtonDialog.onTapClose

        ButtonDialog.init = function(self)
            orig_bd_init(self)
            if canSkinButtonDialog(self) then
                self._ksp_skinned = true
                self._ksp_is_usb = isUSBMTPDialog(self)
                self._ksp_hits = {}
                if self[1] and self[1].free then self[1]:free() end
                self[1] = nil
                local w, h = Screen:getWidth(), Screen:getHeight()
                self.movable = { dimen = Geom:new{ x = 0, y = 0, w = w, h = h } }
                self.dimen = self.movable.dimen
                self.ges_events.TapClose = {
                    GestureRange:new{
                        ges = "tap",
                        range = Geom:new{ x = 0, y = 0, w = w, h = h },
                    },
                }
            else
                self._ksp_skinned = false
            end
        end

        ButtonDialog.setTitle = function(self, title)
            if self._ksp_skinned then
                self.title = title
                UIManager:setDirty(self._ksp_is_usb and self or "all", "ui")
                return
            end
            return orig_bd_setTitle(self, title)
        end

        ButtonDialog.paintTo = function(self, bb, x, y)
            if not self._ksp_skinned then
                return orig_bd_paintTo(self, bb, x, y)
            end
            local ok = pcall(function()
                local theme = getSkinTheme()
                local w, h = Screen:getWidth(), Screen:getHeight()
                local s = function(px) return Screen:scaleBySize(px) end
                local c = theme:getColors()
                local f = theme:getFonts(w, h)
                self._ksp_hits = {}

                local row_btns = (self.buttons and self.buttons[1]) or {}

                if self._ksp_is_usb then
                    -- Pantalla completa oficial Sony PSP Modo USB (KindleMTP vivo!)
                    theme:paintWave(bb, 0, 0, w, h)
                    theme:paintTopStrip(bb, 0, 0, w, "Conexión USB", nil)

                    local cx = math.floor(w / 2)
                    local ic_y = math.floor(h * 0.36)
                    theme:paintFocusGlow(bb, cx, ic_y, s(128))
                    theme:paintIcon(bb, cx, ic_y, s(82), "cat_usb", true)

                    local lines = wrapNoticeLines(self.title, f.hero, w - s(80), 4)
                    local ty = ic_y + s(86)
                    for i, ln in ipairs(lines) do
                        local lw = RenderText:sizeUtf8Text(0, w - s(64), f.hero, ln, true).x
                        theme:paintText(bb, math.floor((w - lw) / 2), ty + (i - 1) * s(38), f.hero, ln, c.fg, w - s(64), c.shadow)
                    end

                    local sub_t = "No desconectes el cable hasta detener la transferencia"
                    local sw = RenderText:sizeUtf8Text(0, w - s(64), f.sub, sub_t, true).x
                    theme:paintText(bb, math.floor((w - sw) / 2), ty + #lines * s(38) + s(18), f.sub, sub_t, c.dim, w - s(64), c.shadow)

                    local by = math.floor(h * 0.76)
                    local col_w = math.floor((w - s(80)) / math.max(1, #row_btns))
                    for i, b in ipairs(row_btns) do
                        local bx = s(40) + (i - 1) * col_w
                        local lbl = tostring(b.text or "Detener")
                        local lw = RenderText:sizeUtf8Text(0, col_w - s(16), f.title, lbl, true).x
                        local lx = bx + math.floor((col_w - lw) / 2)
                        theme:paintText(bb, lx, by, f.title, lbl, c.fg, col_w - s(16), c.shadow)
                        bb:paintRect(lx, by + s(9), lw, math.max(2, s(2)), c.line)
                        table.insert(self._ksp_hits, {
                            x1 = bx, y1 = by - s(36), x2 = bx + col_w, y2 = by + s(34),
                            cb = b.callback,
                        })
                    end

                    theme:paintBottomLegend(bb, 0, 0, w, h, "✕ Toca para detener transferencia USB")
                    self._ksp_band = Geom:new{ x = 0, y = 0, w = w, h = h }
                    self.movable = { dimen = self._ksp_band }
                    self.dimen = self._ksp_band
                else
                    -- Banda cristal Sony PSP centrada para diálogos cortos con título
                    local pad_x = s(36)
                    local lines = wrapNoticeLines(self.title, f.item, w - pad_x * 2, 6)
                    local line_h = s(30)
                    local btn_area_h = s(76)
                    local band_h = math.max(s(176), #lines * line_h + btn_area_h + s(54))
                    local band_y = math.floor((h - band_h) / 2)

                    local dirty_rect = paintPSPGlassBand(bb, theme, 0, band_y, w, band_h)
                    self._ksp_band = Geom:new{ x = 0, y = band_y, w = w, h = band_h }
                    self.movable = { dimen = dirty_rect }
                    self.dimen = dirty_rect

                    local ty = band_y + s(44)
                    for i, ln in ipairs(lines) do
                        local lw = RenderText:sizeUtf8Text(0, w - pad_x * 2, f.item, ln, true).x
                        theme:paintText(bb, math.floor((w - lw) / 2), ty + (i - 1) * line_h, f.item, ln, c.fg, w - pad_x * 2, c.shadow)
                    end

                    local sep_y = band_y + band_h - btn_area_h
                    bb:paintRect(pad_x, sep_y, w - pad_x * 2, 1, c.sep)
                    local by = sep_y + s(46)
                    local col_w = math.floor((w - pad_x * 2) / math.max(1, #row_btns))
                    for i, b in ipairs(row_btns) do
                        local bx = pad_x + (i - 1) * col_w
                        local lbl = tostring(b.text or "OK")
                        local lw = RenderText:sizeUtf8Text(0, col_w - s(16), f.title, lbl, true).x
                        local lx = bx + math.floor((col_w - lw) / 2)
                        theme:paintText(bb, lx, by, f.title, lbl, c.fg, col_w - s(16), c.shadow)
                        bb:paintRect(lx, by + s(8), lw, math.max(2, s(2)), c.line)
                        table.insert(self._ksp_hits, {
                            x1 = bx, y1 = sep_y, x2 = bx + col_w, y2 = band_y + band_h,
                            cb = b.callback,
                        })
                    end
                end
            end)
            if not ok then
                return orig_bd_paintTo(self, bb, x, y)
            end
        end

        ButtonDialog.onTapClose = function(self, arg, ges)
            if not self._ksp_skinned then
                return orig_bd_tap(self, arg, ges)
            end
            local tx, ty = ges.pos.x, ges.pos.y
            for _, hit in ipairs(self._ksp_hits or {}) do
                if tx >= hit.x1 and tx <= hit.x2 and ty >= hit.y1 and ty <= hit.y2 then
                    if hit.cb then hit.cb() end
                    return true
                end
            end
            if self.dismissable ~= false and self._ksp_band and ges.pos:notIntersectWith(self._ksp_band) then
                self:onClose()
            end
            return true
        end
    end

    -- B. Hook reversible para Pantalla de Reposo KSP OS (Vertical y Horizontal nativo!)
    if Screensaver and not orig_ss_setup and type(Screensaver.setup) == "function" then
        orig_ss_setup = Screensaver.setup
        Screensaver.setup = function(self, event, event_message)
            orig_ss_setup(self, event, event_message)
            if self.ui and EXMBSkin.isScreensaverEnabled() then
                local img = EXMBSkin.getSleepScreenFile()
                if img then
                    self.screensaver_type = "random_image"
                    self.image_file = img
                    if self.image and self.image.free then self.image:free() end
                    -- En modo noche el salvapantallas ya reinvierte la imagen entera, portada incluida
                    local night = Screen.night_mode
                    Screen.night_mode = false
                    local ok_book, book_bb = pcall(EXMBSkin.composeSleepBook, self.ui)
                    Screen.night_mode = night
                    self.image = ok_book and book_bb or nil
                    self.show_message = false
                    local tone = EXMBTheme.getToneOf(EXMBTheme.getSavedTheme())
                    self.screensaver_background = (tone == "paper") and "white" or "black"
                end
            end
        end
    end

    if Screensaver and not orig_ss_expects_portrait and type(Screensaver.modeExpectsPortrait) == "function" then
        orig_ss_expects_portrait = Screensaver.modeExpectsPortrait
        Screensaver.modeExpectsPortrait = function(self)
            -- Respetar tanto Vertical como Horizontal cuando la pantalla de reposo KSP OS está activa
            if EXMBSkin.isScreensaverEnabled() and EXMBSkin.getSleepScreenFile() then
                return false
            end
            return orig_ss_expects_portrait(self)
        end
    end

    -- E. Al terminar un tomo, ofrecer el siguiente de la serie (solo si KOReader iba a preguntar)
    if ok_rs and not orig_end_of_book then
        orig_end_of_book = ReaderStatus.onEndOfBook
        ReaderStatus.onEndOfBook = function(self)
            local action = G_reader_settings:readSetting("end_document_action") or "pop-up"
            local top = UIManager:getTopmostVisibleWidget() or {}
            if action == "pop-up" and canSkinReader() and top.name ~= "end_document" then
                local doc = self.ui.document
                Library.storeProps(doc.file, doc)
                local ok_n, next_file, next_title = pcall(Library.nextVolume, doc.file)
                if ok_n and next_file then
                    UIManager:show(Dialogs.PSPConfirmDialog:new{
                        name = "end_document",
                        plugin_path = skin_plugin_path,
                        theme_id = EXMBTheme.getSavedTheme(),
                        header = "Tomo terminado",
                        message = "El siguiente de la serie es «" .. next_title .. "».",
                        ok_text = "Marcar como leído y continuar",
                        cancel_text = "Más opciones",
                        onConfirm = function()
                            self:markBook(true)
                            Library.forgetStatus(doc.file)
                            local ui = self.ui
                            UIManager:nextTick(function() ui:switchDocument(next_file) end)
                        end,
                        onCancel = function() orig_end_of_book(self) end,
                    })
                    return true
                end
            end
            return orig_end_of_book(self)
        end
    end

    -- C. Hook reversible para Menú Superior del Lector (EPUB, PDF y Meguru)
    if ReaderMenu and not orig_reader_menu_show and type(ReaderMenu.onShowMenu) == "function" then
        orig_reader_menu_show = ReaderMenu.onShowMenu
        ReaderMenu.onShowMenu = function(self, tab_index, do_not_show)
            if do_not_show or not canSkinReader() then
                return orig_reader_menu_show(self, tab_index, do_not_show)
            end
            stopHighlightIndicator(self.ui)
            if self.tab_item_table == nil and self.setUpdateItemTable then
                pcall(self.setUpdateItemTable, self)
            end
            local ok_show = pcall(function()
                local menu = ReaderUI_PSP.PSPReaderTopMenu:new{
                    plugin_path = skin_plugin_path,
                    ui = self.ui,
                    tab_item_table = self.tab_item_table,
                    tab_index = tab_index or self.last_tab_index or 1,
                    onCloseMenu = function(last_idx)
                        self.last_tab_index = last_idx or self.last_tab_index
                        self.menu_container = nil
                        if self.onSaveSettings then pcall(self.onSaveSettings, self) end
                    end,
                    onOpenNative = function()
                        orig_reader_menu_show(self, tab_index, false)
                    end,
                    onGoHome = function()
                        EXMBSkin.goHomeFromReader(self.ui)
                    end,
                }
                EXMBTheme.hideKindleStatusBar()
                self.menu_container = menu
                UIManager:show(menu)
            end)
            if not ok_show then
                return orig_reader_menu_show(self, tab_index, do_not_show)
            end
            return true
        end
    end

    -- D. Hook reversible para Panel Inferior del Lector (EPUB CreOptions, PDF KoptOptions y Meguru 5-tabs!)
    if ReaderConfig and not orig_reader_config_show and type(ReaderConfig.onShowConfigMenu) == "function" then
        orig_reader_config_show = ReaderConfig.onShowConfigMenu
        ReaderConfig.onShowConfigMenu = function(self)
            if not canSkinReader() then
                return orig_reader_config_show(self)
            end
            if self.config_dialog then return true end -- ya abierto: no apilar otro
            local captured_options = self.options
            local ok_cfg = pcall(function()
                self.config_dialog = ReaderUI_PSP.PSPConfigDialog:new{
                    plugin_path = skin_plugin_path,
                    document = self.document,
                    ui = self.ui,
                    configurable = self.configurable,
                    config_options = captured_options,
                    panel_index = self.last_panel_index or 1,
                    is_always_active = true,
                    covers_footer = true,
                    close_callback = function()
                        if self.onCloseCallback then self:onCloseCallback() end
                    end,
                    onOpenNative = function()
                        local prev = self.options
                        self.options = captured_options
                        orig_reader_config_show(self)
                        self.options = prev
                    end,
                }
                stopHighlightIndicator(self.ui)
                if self.ui then
                    self.ui:handleEvent(Event:new("DisableHinting"))
                end
                self.config_dialog:onShowConfigPanel(self.last_panel_index or 1)
                UIManager:show(self.config_dialog)
                if self.ui then
                    self.ui:handleEvent(Event:new("HandledAsSwipe"))
                end
            end)
            if not ok_cfg then
                return orig_reader_config_show(self)
            end
            return true
        end
        local orig_swipe_config = ReaderConfig.onSwipeShowConfigMenu
        ReaderConfig.onSwipeShowConfigMenu = function(self, ges)
            local handled = orig_swipe_config(self, ges)
            if handled and self.config_dialog and ges.ges == "pan" then
                self.config_dialog.opened_by_pan = true
            end
            return handled
        end
    end
end

return EXMBSkin
