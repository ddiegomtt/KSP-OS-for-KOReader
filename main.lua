local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local Dispatcher = require("dispatcher")
local InfoMessage = require("ui/widget/infomessage")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")

local EXMBTheme = require("exmb_theme")
local Dialogs = require("exmb_dialogs")
local EXMBSkin = require("exmb_skin")
local EXMBUpdater = require("exmb_updater")
local XMBView = require("exmb_view")

local EXMB_AUTOSTART_KEY = "exmb_autostart"
local kspos_shell_active = nil -- nil = decidir por autostart; true = volver siempre a KSP OS; false = usuario pulsó Salir
local last_cat_index = 2

local EXMB = WidgetContainer:extend{
    name = "kspos",
    is_doc_only = false,
}

function EXMB:onDispatcherRegisterActions()
    Dispatcher:registerAction("exmb_open", {
        category = "none",
        event = "OpenEXMB",
        title = _("Abrir KSP OS (PSP XMB)"),
        general = true,
    })
    Dispatcher:registerAction("exmb_reader_panel", {
        category = "none",
        event = "OpenEXMBReaderPanel",
        title = _("Abrir panel lector KSP OS"),
        reader = true,
    })
    Dispatcher:registerAction("exmb_frontlight", {
        category = "none",
        event = "OpenEXMBFrontlight",
        title = _("Brillo y calidez KSP OS"),
        general = true,
    })
    Dispatcher:registerAction("exmb_update", {
        category = "none",
        event = "CheckEXMBUpdate",
        title = _("Actualización del sistema KSP OS (GitHub)"),
        general = true,
    })
end

function EXMB:init()
    EXMBSkin.install(self.path)
    EXMBSkin.releaseSleepSettings()
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)

    -- Si kspos_shell_active aún no se ha inicializado, respetar ajuste de arranque automático
    if kspos_shell_active == nil then
        kspos_shell_active = G_reader_settings:isTrue(EXMB_AUTOSTART_KEY)
    end
    -- Venimos de "‹ KSP OS" / "Cerrar libro" en el lector: abrir directo el inicio de KSP OS
    if EXMBSkin.consumeHomeRequest() then
        kspos_shell_active = true
    end

    -- Cada vez que KOReader vuelve al inicio / FileManager (ej. al cerrar un libro o pulsar Inicio),
    -- reabrir KSP OS automáticamente mientras el usuario no haya pulsado explícitamente "○ Salir"
    if not self.ui.document and kspos_shell_active then
        UIManager:nextTick(function()
            if kspos_shell_active and not self.active_view then
                self:showXMB()
            end
        end)
    end
end

function EXMB:onOpenEXMB()
    self:showXMB()
    return true
end

function EXMB:onOpenEXMBReaderPanel()
    self:showReaderPanel()
    return true
end

function EXMB:onOpenEXMBFrontlight()
    UIManager:show(Dialogs.PSPFrontlightView:new{
        plugin_path = self.path,
        theme_id = EXMBTheme.getSavedTheme(),
    })
    return true
end

function EXMB:onCheckEXMBUpdate()
    EXMBUpdater.startUpdateCheck(self.path, EXMBTheme.getSavedTheme())
    return true
end

function EXMB:isBootAutostartInstalled()
    return lfs.attributes("/etc/upstart/koreader-autostart.conf", "mode") == "file"
        and lfs.attributes("/mnt/us/ENABLE_KOREADER_BOOT", "mode") == "file"
end

function EXMB:runBootScript(script_name, confirm_msg, done_title)
    local p1 = self.path .. "/assets/scripts/" .. script_name
    local p2 = "/mnt/us/" .. script_name
    local target = (lfs.attributes(p1, "mode") == "file") and p1 or ((lfs.attributes(p2, "mode") == "file") and p2 or nil)
    if not target then
        UIManager:show(InfoMessage:new{
            text = "No se encontró el script:\n" .. script_name,
        })
        return
    end
    UIManager:show(ConfirmBox:new{
        text = confirm_msg,
        ok_text = _("Ejecutar"),
        cancel_text = _("Cancelar"),
        ok_callback = function()
            local fh = io.popen('/bin/sh "' .. target .. '" 2>&1')
            local out = ""
            if fh then
                out = fh:read("*a") or ""
                fh:close()
            end
            out = out:gsub("^%s+", ""):gsub("%s+$", "")
            if out == "" then out = done_title end
            UIManager:show(InfoMessage:new{
                text = out,
                timeout = 6,
            })
        end,
    })
end

function EXMB:addToMainMenu(menu_items)
    local sub = {
        {
            text = _("Abrir KSP OS"),
            callback = function()
                self:showXMB()
            end,
        },
    }

    if self.ui and self.ui.document then
        table.insert(sub, {
            text = _("Abrir panel lector PSP"),
            callback = function()
                self:showReaderPanel()
            end,
        })
    end

    table.insert(sub, {
        text_func = function()
            local cur = EXMBTheme.getSavedTheme()
            return _("Tema visual: ") .. (EXMBTheme.THEME_LABELS[cur] or cur)
        end,
        callback = function(touchmenu_instance)
            EXMBTheme.cycleTheme(EXMBTheme.getSavedTheme())
            if touchmenu_instance and touchmenu_instance.updateItems then
                touchmenu_instance:updateItems()
            end
        end,
    })

    table.insert(sub, {
        text = _("Actualización del sistema (GitHub)"),
        sub_item_table = {
            {
                text = _("Buscar actualización ahora"),
                callback = function()
                    EXMBUpdater.startUpdateCheck(self.path, EXMBTheme.getSavedTheme())
                end,
            },
            {
                text_func = function()
                    local r = EXMBUpdater.getRepo()
                    return _("Repositorio GitHub: ") .. (r ~= "" and r or _("Sin configurar"))
                end,
                callback = function(touchmenu_instance)
                    EXMBUpdater.promptConfigureRepo(function()
                        if touchmenu_instance and touchmenu_instance.updateItems then
                            touchmenu_instance:updateItems()
                        end
                    end)
                end,
            },
            {
                text = _("Versión instalada: v") .. EXMBUpdater.VERSION,
                enabled = false,
            },
        },
    })

    table.insert(sub, {
        text = _("Menús PSP en lector y Meguru"),
        checked_func = function()
            return EXMBSkin.isReaderSkinEnabled()
        end,
        callback = function()
            local nxt = not EXMBSkin.isReaderSkinEnabled()
            G_reader_settings:saveSetting(EXMBSkin.SKIN_READER_KEY, nxt)
        end,
    })

    table.insert(sub, {
        text = _("Pantalla de reposo KSP OS (Vertical/Horizontal)"),
        checked_func = function()
            return EXMBSkin.isScreensaverEnabled()
        end,
        callback = function()
            local nxt = not EXMBSkin.isScreensaverEnabled()
            G_reader_settings:saveSetting(EXMBSkin.SKIN_SLEEP_KEY, nxt)
        end,
    })

    table.insert(sub, {
        text = _("Notificaciones en barra superior PSP"),
        checked_func = function()
            return EXMBSkin.isNotificationSkinEnabled()
        end,
        callback = function()
            local nxt = not EXMBSkin.isNotificationSkinEnabled()
            G_reader_settings:saveSetting(EXMBSkin.SKIN_NOTIF_KEY, nxt)
        end,
    })

    table.insert(sub, {
        text = _("Abrir KSP OS al iniciar KOReader"),
        checked_func = function()
            return G_reader_settings:isTrue(EXMB_AUTOSTART_KEY)
        end,
        callback = function()
            local nxt = not G_reader_settings:isTrue(EXMB_AUTOSTART_KEY)
            G_reader_settings:saveSetting(EXMB_AUTOSTART_KEY, nxt)
        end,
    })

    if EXMBTheme.supportsKindleBootAutostart() then
        table.insert(sub, {
            text_func = function()
                return self:isBootAutostartInstalled()
                    and _("Arranque Kindle en KOReader (Activado)")
                    or _("Arranque Kindle en KOReader (Desactivado)")
            end,
            sub_item_table = {
                {
                    text_func = function()
                        local st = EXMBTheme.getBootStyle()
                        return _("Estilo pantalla de carga: ") .. (EXMBTheme.BOOT_STYLE_LABELS[st] or st)
                    end,
                    callback = function(touchmenu_instance)
                        EXMBTheme.cycleBootStyle(self.path)
                        if touchmenu_instance and touchmenu_instance.updateItems then
                            touchmenu_instance:updateItems()
                        end
                    end,
                },
                {
                    text = _("Instalar arranque automático en KOReader"),
                    callback = function()
                        self:runBootScript(
                            "instalar_arranque_koreader.sh",
                            _("¿Instalar el arranque automático para que el Kindle encienda directamente en KOReader?"),
                            _("Arranque automático instalado.")
                        )
                    end,
                },
                {
                    text = _("Desinstalar arranque automático en KOReader"),
                    callback = function()
                        self:runBootScript(
                            "desinstalar_arranque_koreader.sh",
                            _("¿Desinstalar el arranque automático de KOReader y restaurar el inicio normal del Kindle?"),
                            _("Arranque automático desinstalado.")
                        )
                    end,
                },
            },
        })
    end

    menu_items.kspos_menu = {
        text = _("KSP OS"),
        sorting_hint = "tools",
        sub_item_table = sub,
    }
end

function EXMB:showReaderPanel()
    UIManager:show(EXMBSkin.PSPReaderPanel:new{
        plugin_path = self.path,
        ui = self.ui,
        theme_id = EXMBTheme.getSavedTheme(),
        onOpenHome = function()
            kspos_shell_active = true
            if self.ui and self.ui.document then
                EXMBSkin.goHomeFromReader(self.ui)
            else
                self:showXMB()
            end
        end,
    })
end

function EXMB:showXMB()
    if self.active_view then return end
    kspos_shell_active = true
    G_reader_settings:saveSetting("kspos_shell_active", true)
    G_reader_settings:saveSetting("kshos_shell_active", false)
    EXMBTheme.hideKindleStatusBar()
    local view
    view = XMBView:new{
        plugin_path = self.path,
        ui = self.ui,
        cat_index = last_cat_index,
        onOpenBook = function(filepath, after_open)
            last_cat_index = view.cat_index or last_cat_index
            kspos_shell_active = true -- Al cerrar el libro volverá automáticamente a KSP OS!
            self.active_view = nil
            UIManager:close(view)
            ReaderUI:showReader(filepath, nil, nil, nil, after_open)
        end,
        onCloseXMB = function()
            last_cat_index = view.cat_index or last_cat_index
            kspos_shell_active = false -- El usuario salió explícitamente a KOReader nativo
            G_reader_settings:saveSetting("kspos_shell_active", false)
            self.active_view = nil
            UIManager:close(view)
        end,
        onClosed = function()
            if view and view.cat_index then
                last_cat_index = view.cat_index
            end
            self.active_view = nil
        end,
    }
    self.active_view = view
    UIManager:show(view)
    if G_reader_settings:readSetting(EXMBUpdater.NEWS_KEY) ~= EXMBUpdater.VERSION then
        EXMBUpdater.showNews(self.path)
    end
end

return EXMB
