local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local Notification = require("ui/widget/notification")
local RenderText = require("ui/rendertext")
local Screen = Device.screen
local UIManager = require("ui/uimanager")
local util = require("util")

local EXMBTheme = require("exmb_theme")
local Dialogs = require("exmb_dialogs")
local ReaderUI_PSP = require("exmb_reader_ui")

local ok_ss, Screensaver = pcall(require, "ui/screensaver")
if not ok_ss then Screensaver = nil end

local ok_rm, ReaderMenu = pcall(require, "apps/reader/modules/readermenu")
if not ok_rm then ReaderMenu = nil end

local ok_rc, ReaderConfig = pcall(require, "apps/reader/modules/readerconfig")
if not ok_rc then ReaderConfig = nil end

local EXMBSkin = {}
EXMBSkin.SKIN_NOTIF_KEY = "exmb_skin_notifications"
EXMBSkin.SKIN_SLEEP_KEY = "kspos_screensaver_enabled"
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
                if self.ui then self.ui:handleEvent(Event:new("ShowSearch")) end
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
            label = "Brillo y calidez PSP",
            cb = function()
                UIManager:close(self)
                if Device:hasFrontlight() then
                    UIManager:show(Dialogs.PSPFrontlightView:new{
                        plugin_path = self.plugin_path,
                        theme_id = self.theme.theme,
                    })
                end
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
            label = "Inicio e-XMB",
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
end

function PSPReaderPanel:onCloseWidget()
    if self.theme then self.theme:free() end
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
                    UIManager:setDirty(self, "ui")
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
local orig_ss_setup = nil
local orig_ss_expects_portrait = nil
local orig_reader_menu_show = nil
local orig_reader_config_show = nil
local skin_theme = nil
local skin_plugin_path = nil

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

function EXMBSkin.syncKOReaderSleepSetting()
    if not EXMBSkin.isScreensaverEnabled() then return end
    local img = EXMBSkin.getSleepScreenFile()
    if img then
        G_reader_settings:saveSetting("screensaver_type", "document_cover")
        G_reader_settings:saveSetting("screensaver_document_cover", img)
        G_reader_settings:makeFalse("screensaver_show_message")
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

function EXMBSkin.install(plugin_path)
    skin_plugin_path = plugin_path

    -- A. Hook reversible para Notification (barra superior translúcida PSP)
    if not orig_notif_paintTo and type(Notification.paintTo) == "function" then
        orig_notif_paintTo = Notification.paintTo
        Notification.paintTo = function(self, bb, x, y)
            if not EXMBSkin.isNotificationSkinEnabled() or not skin_plugin_path then
                return orig_notif_paintTo(self, bb, x, y)
            end
            local ok = pcall(function()
                local saved_theme = EXMBTheme.getSavedTheme()
                if not skin_theme then
                    skin_theme = EXMBTheme:new(skin_plugin_path, saved_theme)
                else
                    skin_theme:setTheme(saved_theme)
                end
                local w = Screen:getWidth()
                local bar_h = skin_theme:paintTopStrip(bb, 0, 0, w, tostring(self.text or ""), nil)
                if self.frame then
                    self.frame.dimen = Geom:new{ x = 0, y = 0, w = w, h = bar_h + Screen:scaleBySize(12) }
                end
            end)
            if not ok then
                return orig_notif_paintTo(self, bb, x, y)
            end
        end
    end

    -- B. Hook reversible para Pantalla de Reposo KSP OS (Vertical y Horizontal nativo!)
    if Screensaver and not orig_ss_setup and type(Screensaver.setup) == "function" then
        orig_ss_setup = Screensaver.setup
        Screensaver.setup = function(self, event, event_message)
            orig_ss_setup(self, event, event_message)
            if EXMBSkin.isScreensaverEnabled() then
                local img = EXMBSkin.getSleepScreenFile()
                if img then
                    self.screensaver_type = "random_image"
                    self.image_file = img
                    self.image = nil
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

    -- C. Hook reversible para Menú Superior del Lector (EPUB, PDF y Meguru)
    if ReaderMenu and not orig_reader_menu_show and type(ReaderMenu.onShowMenu) == "function" then
        orig_reader_menu_show = ReaderMenu.onShowMenu
        ReaderMenu.onShowMenu = function(self, tab_index, do_not_show)
            if do_not_show or not EXMBSkin.isReaderSkinEnabled() or not skin_plugin_path then
                return orig_reader_menu_show(self, tab_index, do_not_show)
            end
            if self.ui and self.ui.keyselection and self.ui.keyselection.stopHighlightIndicator then
                pcall(self.ui.keyselection.stopHighlightIndicator, self.ui.keyselection, true)
            end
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
                        if self.onCloseReaderMenu then pcall(self.onCloseReaderMenu, self) end
                    end,
                    onOpenNative = function()
                        orig_reader_menu_show(self, tab_index, false)
                    end,
                    onGoHome = function()
                        if self.ui and self.ui.onClose then
                            self.ui:onClose()
                        end
                    end,
                }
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
            if not EXMBSkin.isReaderSkinEnabled() or not skin_plugin_path then
                return orig_reader_config_show(self)
            end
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
                if self.ui and self.ui.keyselection and self.ui.keyselection.stopHighlightIndicator then
                    pcall(self.ui.keyselection.stopHighlightIndicator, self.ui.keyselection, true)
                end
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
    end
end

function EXMBSkin.free()
    if skin_theme then
        skin_theme:free()
        skin_theme = nil
    end
end

return EXMBSkin
