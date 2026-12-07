local Device = require("device")
local Dispatcher = require("dispatcher")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")

local EXMBTheme = require("exmb_theme")
local Dialogs = require("exmb_dialogs")
local EXMBSkin = require("exmb_skin")
local EXMBUpdater = require("exmb_updater")
local XMBView = require("exmb_view")

local EXMB_AUTOSTART_KEY = "exmb_autostart"
local autostart_done = false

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
    self:onDispatcherRegisterActions()
    self.ui.menu:registerToMainMenu(self)

    if not self.ui.document and not autostart_done and G_reader_settings:isTrue(EXMB_AUTOSTART_KEY) then
        autostart_done = true
        UIManager:nextTick(function()
            self:showXMB()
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
    if Device:hasFrontlight() then
        UIManager:show(Dialogs.PSPFrontlightView:new{
            plugin_path = self.path,
            theme_id = EXMBTheme.getSavedTheme(),
        })
    end
    return true
end

function EXMB:onCheckEXMBUpdate()
    EXMBUpdater.startUpdateCheck(self.path, EXMBTheme.getSavedTheme())
    return true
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
            self:showXMB()
        end,
    })
end

function EXMB:showXMB()
    if self.active_view then return end
    local view
    view = XMBView:new{
        plugin_path = self.path,
        ui = self.ui,
        onOpenBook = function(filepath)
            self.active_view = nil
            UIManager:close(view)
            ReaderUI:showReader(filepath)
        end,
        onCloseXMB = function()
            self.active_view = nil
            UIManager:close(view)
        end,
        onClosed = function()
            self.active_view = nil
        end,
    }
    self.active_view = view
    UIManager:show(view)
end

return EXMB
