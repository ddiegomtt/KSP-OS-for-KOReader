local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local DocSettings = require("docsettings")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local ReadHistory = require("readhistory")
local RenderText = require("ui/rendertext")
local Screen = Device.screen
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local ffiUtil = require("ffi/util")
local util = require("util")

local ok_rc, ReadCollection = pcall(require, "readcollection")
if not ok_rc then ReadCollection = nil end

local ok_nm, NetworkMgr = pcall(require, "ui/network/manager")
if not ok_nm then NetworkMgr = nil end

local EXMBTheme = require("exmb_theme")
local Dialogs = require("exmb_dialogs")
local EXMBSkin = require("exmb_skin")
local EXMBUpdater = require("exmb_updater")
local Library = require("exmb_library")
local Metadata = require("exmb_metadata")
local Notes = require("exmb_notes")
local Storage = require("exmb_storage")

local EXMB_AUTOSTART_KEY = "exmb_autostart"

local BOOK_EXTS = {
    epub = true, pdf = true, mobi = true, azw3 = true,
    fb2 = true, djvu = true, txt = true, rtf = true, html = true,
}

local MANGA_EXTS = {
    cbz = true, cbr = true, cb7 = true, cbt = true, pdf = true, meguru = true,
}

local ALL_EXTS = {
    epub = true, pdf = true, mobi = true, azw3 = true,
    fb2 = true, djvu = true, txt = true, rtf = true, html = true,
    cbz = true, cbr = true, cb7 = true, cbt = true, meguru = true,
}

local function firstExistingDir(candidates)
    for _, dir in ipairs(candidates) do
        if dir and lfs.attributes(dir, "mode") == "directory" then
            return dir
        end
    end
    return candidates[#candidates]
end

------------------------------------------------------------------------
-- XMBView: Interfaz principal Sony PSP XMB con assets 100% prerenderizados
------------------------------------------------------------------------
local XMBView = InputContainer:extend{
    plugin_path = nil,
    ui = nil,
    onOpenBook = nil,
    onCloseXMB = nil,
    onClosed = nil,
    cat_index = 2, -- Inicia en "Leyendo"
    item_index = 1,
    refresh_counter = 0,
    covers_fullscreen = true,
}

function XMBView:init()
    self.theme = EXMBTheme:new(self.plugin_path)
    self.theme.on_covers_ready = function()
        UIManager:setDirty(self, "ui")
        self:scheduleBackdrop()
    end
    self.backdrop_func = function() self:showBackdrop() end
    self.hit_cats = {}
    self.hit_items = {}
    self.hit_quick_rows = {}
    self.quick_open = false
    self.quick_focus = 1
    self.drill_stack = {}

    self:updateLayoutMetrics()
    self:registerHardwareKeys()
    Library.forgetStatus(G_reader_settings:readSetting("lastfile"))
    self:buildCategories()
    self:resetIndex()
end

function XMBView:onShow()
    self:scheduleBackdrop()
end

-- Al entrar en una lista el foco va al primer libro, no a "Buscar y ordenar" ni a "Autores"
function XMBView:resetIndex()
    self.item_index = 1
    for i, it in ipairs(self:getActiveItems()) do
        if not it.is_tool then
            self.item_index = i
            break
        end
    end
end

-- Al despertar tras un rato, lo normal es seguir leyendo: vuelve al último libro
local RESUME_AFTER = 10 * 60

function XMBView:onSuspend()
    self.suspended_at = os.time()
end

function XMBView:onResume()
    local slept = self.suspended_at and os.time() - self.suspended_at or 0
    self.suspended_at = nil
    if slept < RESUME_AFTER or self.quick_open then return end
    self.categories[self.cat_index].items = nil
    self.cat_index = 2
    self.categories[2].items = nil
    self.drill_stack = {}
    self:resetIndex()
    self:triggerRefresh()
end

------------------------------------------------------------------------
-- Fondo del libro (PIC1): aparece al detenerse en un libro con portada
------------------------------------------------------------------------
function XMBView:activeCover()
    local item = self:getActiveItems()[self.item_index]
    return item and (item.filepath or item.cover)
end

function XMBView:scheduleBackdrop()
    UIManager:unschedule(self.backdrop_func)
    if G_reader_settings:nilOrTrue(EXMBTheme.BACKDROP_KEY) then
        UIManager:scheduleIn(1.5, self.backdrop_func)
    end
end

function XMBView:showBackdrop()
    local fp = self:activeCover()
    if self.backdrop == fp or self.quick_open or not EXMBTheme.hasCover(fp) then return end
    local stack = UIManager._window_stack
    if not stack or stack[#stack].widget ~= self then return end
    self.backdrop = fp
    UIManager:setDirty(self, "ui")
end

function XMBView:registerHardwareKeys()
    if not (Device:hasKeys() or Device:hasDPad()) then return end
    local Input = Device.input
    self.key_events = {
        KeyDown  = { { Input.group.PgFwd }, { "Down" } },
        KeyUp    = { { Input.group.PgBack }, { "Up" } },
        KeyLeft  = { { "Left" } },
        KeyRight = { { "Right" } },
        KeySelect = { { "Press" }, { "Enter" }, { "Center" } },
        KeyBack  = { { Input.group.Back } },
    }
end

function XMBView:onKeyDown()
    if self.quick_open then
        local max_q = #self.hit_quick_rows
        if self.quick_focus < max_q then
            self.quick_focus = self.quick_focus + 1
            UIManager:setDirty(self, "ui")
        end
        return true
    end
    local items = self:getActiveItems()
    if self.item_index < #items then
        self.item_index = self.item_index + 1
        self:triggerRefresh()
    end
    return true
end

function XMBView:onKeyUp()
    if self.quick_open then
        if self.quick_focus > 1 then
            self.quick_focus = self.quick_focus - 1
            UIManager:setDirty(self, "ui")
        end
        return true
    end
    if self.item_index > 1 then
        self.item_index = self.item_index - 1
        self:triggerRefresh()
    end
    return true
end

function XMBView:onKeyLeft()
    if self.quick_open then
        self.quick_open = false
        UIManager:setDirty(self, "ui")
        return true
    end
    if #self.drill_stack > 0 then
        self:popDrill()
    else
        self:switchCategory(self.cat_index - 1)
    end
    return true
end

function XMBView:onKeyRight()
    if self.quick_open then return true end
    self:switchCategory(self.cat_index + 1)
    return true
end

-- No llamarlo KeyPress: taparía InputContainer:onKeyPress y cualquier tecla abriría el ítem
function XMBView:onKeySelect()
    if self.quick_open then
        local row = self.hit_quick_rows[self.quick_focus]
        if row and row.action then row.action() end
        return true
    end
    self:activateCurrentItem()
    return true
end

function XMBView:onKeyBack()
    if self.quick_open then
        self.quick_open = false
        UIManager:setDirty(self, "ui")
        return true
    end
    if #self.drill_stack > 0 then
        self:popDrill()
        return true
    end
    self:promptExitChoice()
    return true
end

function XMBView:updateLayoutMetrics()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.ges_events = {
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
        Tap   = { GestureRange:new{ ges = "tap",   range = self.dimen } },
        Hold  = { GestureRange:new{ ges = "hold",  range = self.dimen } },
    }
end

function XMBView:onScreenResize()
    self.theme:clearCache()
    self:updateLayoutMetrics()
    UIManager:setDirty(self, "full")
    return true
end

function XMBView:onCharging()
    UIManager:setDirty(self, "ui")
    return false
end

function XMBView:onNotCharging()
    UIManager:setDirty(self, "ui")
    return false
end

function XMBView:onExit()
    UIManager:close(self)
    return false
end

function XMBView:onRestart()
    UIManager:close(self)
    return false
end

function XMBView:exitToKindle()
    if G_reader_settings then
        G_reader_settings:saveSetting("kspos_shell_active", false)
    end
    EXMBTheme.restoreKindleStatusBar()
    UIManager:close(self)
    UIManager:broadcastEvent(Event:new("Exit"))
    UIManager:nextTick(function()
        if UIManager.quit then
            pcall(UIManager.quit, UIManager, 0)
        end
    end)
end

function XMBView:getExitSystemLabel()
    if Device:isKindle() then return "Salir a Kindle" end
    if Device:isKobo() then return "Salir a Nickel (Kobo)" end
    if Device:isPocketBook() then return "Salir a PocketBook" end
    if Device:isAndroid() then return "Salir a Android" end
    return "Salir de KOReader"
end

function XMBView:promptExitChoice()
    local sys_lbl = self:getExitSystemLabel()
    UIManager:show(Dialogs.PSPConfirmDialog:new{
        plugin_path = self.plugin_path,
        theme_id = self.theme.theme,
        header = "Salir de KSP OS",
        message = "¿Quieres cerrar KOReader por completo, o volver al explorador nativo de KOReader?",
        ok_text = sys_lbl,
        cancel_text = "Ir a KOReader nativo",
        onConfirm = function()
            self:exitToKindle()
        end,
        onCancel = function()
            if self.onCloseXMB then self.onCloseXMB() end
        end,
    })
end

function XMBView:onCloseWidget()
    UIManager:unschedule(self.backdrop_func)
    Library.stopIndexing()
    if self.theme then
        self.theme:free()
    end
    if self.onClosed then
        self.onClosed()
    end
end

------------------------------------------------------------------------
-- Integración nativa con el árbol completo de menús/plugins de KOReader
------------------------------------------------------------------------
function XMBView:ensureKOReaderMenu()
    if not self.ui or not self.ui.menu then return nil end
    if self.ui.menu.tab_item_table == nil and self.ui.menu.setUpdateItemTable then
        pcall(self.ui.menu.setUpdateItemTable, self.ui.menu)
    end
    return self.ui.menu
end

function XMBView:makeTouchMenuProxy()
    local view = self
    return {
        updateItems = function()
            view:refreshCurrentDrill()
            UIManager:setDirty(view, "ui")
        end,
        closeMenu = function()
            UIManager:setDirty(view, "ui")
        end,
    }
end

function XMBView:convertKOReaderMenuEntries(entries, back_label)
    local items = {}
    if back_label then
        table.insert(items, {
            title = "Volver",
            sub = back_label,
            icon = "sub_back",
            action = function()
                self:popDrill()
            end,
        })
    end
    if type(entries) ~= "table" then return items end

    local proxy = self:makeTouchMenuProxy()
    for _, entry in ipairs(entries) do
        if type(entry) == "table" then
            local title = nil
            if type(entry.text_func) == "function" then
                local ok_t, val = pcall(entry.text_func)
                if ok_t then title = val end
            else
                title = entry.text
            end

            if title and title ~= "" and title ~= "e-XMB (PSP)" and title ~= "KSP OS" then
                local enabled = true
                if type(entry.enabled_func) == "function" then
                    local ok_e, en = pcall(entry.enabled_func)
                    if ok_e and en == false then enabled = false end
                end

                local sub_table = entry.sub_item_table
                if not sub_table and type(entry.sub_item_table_func) == "function" then
                    local ok_s, st = pcall(entry.sub_item_table_func)
                    if ok_s and type(st) == "table" then sub_table = st end
                end

                local has_sub = (type(sub_table) == "table" and #sub_table > 0)
                    or (type(entry.sub_item_table_func) == "function")

                local sub_text = ""
                if type(entry.checked_func) == "function" then
                    local ok_c, chk = pcall(entry.checked_func)
                    if ok_c then
                        if entry.radio then
                            sub_text = chk and "● Seleccionado" or "○ No seleccionado"
                        else
                            sub_text = chk and "● Activado" or "○ Desactivado"
                        end
                    end
                elseif has_sub then
                    sub_text = "Abrir submenú ›"
                elseif not enabled then
                    sub_text = "No disponible"
                end

                local icon_name = has_sub and "sub_folder" or "sub_setting"
                local captured_entry = entry
                local captured_title = title

                table.insert(items, {
                    title = title,
                    sub = sub_text,
                    icon = icon_name,
                    action = function()
                        if not enabled then return end
                        if has_sub then
                            local loader = function()
                                local resolved_sub = captured_entry.sub_item_table
                                if type(captured_entry.sub_item_table_func) == "function" then
                                    local ok_r, res = pcall(captured_entry.sub_item_table_func)
                                    if ok_r and type(res) == "table" then resolved_sub = res end
                                end
                                return self:convertKOReaderMenuEntries(resolved_sub, "Subir desde " .. captured_title)
                            end
                            self:pushDrill(captured_title, loader(), loader)
                        elseif captured_entry.tap_input or captured_entry.tap_input_func then
                            self:onInput(captured_entry.tap_input or captured_entry.tap_input_func())
                        else
                            local callback = captured_entry.callback
                                or (captured_entry.callback_func and captured_entry.callback_func())
                            if type(callback) == "function" then
                                pcall(callback, proxy)
                                self:refreshCurrentDrill()
                                self:triggerRefresh()
                            end
                        end
                    end,
                })
            end
        end
    end
    return items
end

function XMBView:findKOReaderTabByIcon(icon_id)
    local menu = self:ensureKOReaderMenu()
    if not menu or not menu.tab_item_table then return nil end
    for _, tab in ipairs(menu.tab_item_table) do
        if tab and tab.icon == icon_id then return tab end
    end
    return nil
end

function XMBView:findMenuItemByKey(key)
    local menu = self:ensureKOReaderMenu()
    if not menu or not menu.menu_items then return nil end
    return menu.menu_items[key]
end

------------------------------------------------------------------------
-- Lectura de historial, carpetas y colecciones reales
------------------------------------------------------------------------
function XMBView:readProgressText(item)
    local parts = {}
    local info = Library.getReadingInfo(item.filepath)
    if info.status == "complete" then
        table.insert(parts, "Terminado")
    elseif info.pct then
        local pct_str = string.format("Leído %d%%", math.floor(info.pct * 100 + 0.5))
        table.insert(parts, item.is_last_read and ("Continuar · " .. pct_str) or pct_str)
        if info.left then table.insert(parts, "Quedan ~ " .. Library.formatDuration(info.left)) end
    end
    local ext = item.filepath:match("%.([^%.]+)$")
    if ext and not info.left then table.insert(parts, ext:upper()) end -- con tiempo restante no cabe todo
    if info.last and not info.left then table.insert(parts, os.date("%d/%m %H:%M", info.last)) end
    return table.concat(parts, "  ·  ")
end

-- El progreso exige abrir el .sdr de cada libro: solo se lee para la fila activa
function XMBView:getItemSub(item)
    if item.sub == nil and item.filepath then
        local sub = self:readProgressText(item)
        item.sub = sub ~= "" and sub or item.filepath
    elseif item.sub == nil and item.series_files then
        local read = 0
        for _, f in ipairs(item.series_files) do
            if Library.getStatus(f.filepath) == "complete" then read = read + 1 end
        end
        item.sub = string.format("Serie  ·  %d tomos  ·  %d %s ›", #item.series_files, read, read == 1 and "leído" or "leídos")
    end
    return item.sub
end

function XMBView:getRecentBooks()
    local items, finished = {}, {}
    pcall(ReadHistory.reload, ReadHistory)
    for i, entry in ipairs(ReadHistory.hist or {}) do
        if i > 18 then break end
        if entry.file and util.fileExists(entry.file) then
            -- Los terminados bajan al final: el primero es siempre el libro que se sigue leyendo
            local list = Library.getStatus(entry.file) == "complete" and finished or items
            table.insert(list, Library.newItem(entry.file))
        end
    end
    if items[1] then items[1].is_last_read = true end
    for _, it in ipairs(finished) do table.insert(items, it) end
    if #items == 0 then
        table.insert(items, {
            title = "Sin lecturas recientes",
            sub = "Abre un libro desde Biblioteca o Manga",
            icon = "sub_book",
        })
    end
    return items
end

-- Carpetas y archivos de un directorio, sin ordenar
function XMBView:readDir(dir_path, extensions)
    local entries = {}
    if lfs.attributes(dir_path, "mode") ~= "directory" then return entries end
    for name in lfs.dir(dir_path) do
        if name ~= "." and name ~= ".." and name:sub(1, 1) ~= "." and not name:match("%.sdr$") then
            local full = dir_path .. "/" .. name
            local mode = lfs.attributes(full, "mode")
            if mode == "directory" then
                table.insert(entries, {
                    title = name,
                    sub = "Carpeta",
                    icon = "sub_folder",
                    dirpath = full,
                    action = function()
                        local loader = function()
                            return self:scanFolder(full, extensions, true)
                        end
                        self:pushDrill(name, loader(), loader)
                    end,
                })
            elseif mode == "file" then
                local ext = name:match("%.([^%.]+)$")
                local ext_low = ext and ext:lower() or ""
                if not extensions or (ext and extensions[ext_low]) then
                    local is_readable = ALL_EXTS[ext_low] and true or false
                    local sub
                    if not is_readable then
                        local sz = lfs.attributes(full, "size") or 0
                        local sz_str = (sz >= 1048576) and string.format("%.1f MB", sz / 1048576)
                            or string.format("%d KB", math.max(1, math.floor(sz / 1024)))
                        sub = (ext_low ~= "" and (ext_low:upper() .. "  ·  ") or "") .. sz_str
                    end
                    table.insert(entries, {
                        title = is_readable and name:gsub("%.[^%.]+$", "") or name,
                        sub = sub,
                        icon = is_readable and "sub_book" or "sub_folder",
                        filepath = is_readable and full or nil,
                        any_filepath = full,
                    })
                end
            end
        end
    end

    return entries
end

function XMBView:scanFolder(dir_path, extensions, include_back)
    local folders, files = {}, {}
    if lfs.attributes(dir_path, "mode") ~= "directory" then
        return {
            { title = "Carpeta no encontrada", sub = dir_path, icon = "sub_folder" },
        }
    end
    for _, it in ipairs(self:readDir(dir_path, extensions)) do
        table.insert(it.dirpath and folders or files, it)
    end

    Library.sortByTitle(folders)
    if extensions then
        files = self:arrangeBooks(files, true)
    else
        Library.sortByTitle(files)
    end

    local items = {}
    if include_back then
        table.insert(items, {
            title = "Volver",
            sub = "Subir al nivel anterior",
            icon = "sub_back",
            action = function() self:popDrill() end,
        })
    end
    for _, f in ipairs(folders) do table.insert(items, f) end
    for _, f in ipairs(files) do table.insert(items, f) end

    if (#items == 0) or (include_back and #items == 1) then
        table.insert(items, { title = "Carpeta vacía", sub = dir_path, icon = "sub_folder" })
    end
    return items
end

-- Ordena los libros y agrupa los que forman serie.
-- in_folder: si la carpeta entera ya es una serie, no se añade otro nivel.
function XMBView:arrangeBooks(files, in_folder)
    Library.sortFiles(files)
    if not Library.isGrouping() then return files end
    local list = Library.groupSeries(files)
    if in_folder and #list == 1 and list[1].files then return list[1].files end
    for i, g in ipairs(list) do
        if g.files then
            list[i] = {
                title = g.series,
                icon = "sub_folder",
                cover = g.files[1].filepath,
                series_files = g.files,
                action = function() self:openSeries(g) end,
            }
        end
    end
    return list
end

function XMBView:openSeries(group)
    local loader = function()
        local items = {
            { title = "Volver", sub = "Subir al nivel anterior", icon = "sub_back", action = function() self:popDrill() end },
        }
        for _, f in ipairs(group.files) do
            if util.fileExists(f.filepath) then table.insert(items, f) end
        end
        return items
    end
    local items = loader()
    self:pushDrill(group.series, items, loader)
    -- Directo al primer tomo sin terminar
    for i = 2, #items do
        if Library.getStatus(items[i].filepath) ~= "complete" then
            self.item_index = i
            break
        end
    end
end

-- Listado principal de Biblioteca, Libros y Manga. dirs: { { ruta, etiqueta }, ... }
function XMBView:listBooks(dirs, exts)
    local wanted = Library.getFilter()
    local paths = {}
    for _, d in ipairs(dirs) do table.insert(paths, d[1]) end

    local items = {
        {
            title = "Buscar y ordenar",
            sub = Library.SORT_LABELS[Library.getSort()] .. "  ·  " .. Library.FILTER_LABELS[wanted] .. " ›",
            icon = "ic_search",
            is_tool = true,
            action = function()
                local loader = function() return self:buildLibraryTools(paths, exts) end
                self:pushDrill("Buscar y ordenar", loader(), loader)
            end,
        },
    }

    if exts ~= MANGA_EXTS then
        table.insert(items, {
            title = "Autores",
            sub = "Libros de cada autor ›",
            icon = "cat_books",
            is_tool = true,
            action = function() self:openAuthors(paths, exts) end,
        })
    end
    local tools = #items

    local folders, files, seen = {}, {}, {}
    if wanted ~= "all" then
        files = Library.filter(Library.walk(paths, exts), wanted)
    else
        for _, d in ipairs(dirs) do
            local dir, label = d[1], d[2]
            for _, it in ipairs(self:readDir(dir, exts)) do
                local path = it.dirpath or it.filepath
                if not seen[path] then
                    seen[path] = true
                    if it.dirpath and label then it.sub = "Carpeta · " .. label end
                    table.insert(it.dirpath and folders or files, it)
                end
            end
        end
    end
    -- Autor y serie de los libros nunca abiertos se leen en segundo plano, una sola vez por libro
    if Library.isGrouping() or Library.getSort() == "author" then
        self:indexBooks(files)
    end

    Library.sortByTitle(folders)
    for _, f in ipairs(folders) do table.insert(items, f) end
    for _, f in ipairs(self:arrangeBooks(files)) do table.insert(items, f) end
    if #items == tools then
        table.insert(items, wanted == "all"
            and { title = "Biblioteca vacía", sub = "Copia libros o mangas en Books / Mangas", icon = "sub_folder" }
            or { title = "Ningún libro coincide", sub = "Filtro: " .. Library.FILTER_LABELS[wanted], icon = "sub_folder" })
    end
    return items
end

function XMBView:indexBooks(files)
    Library.startIndexing(files,
        function() return os.time() - (self.last_input or 0) >= 2 and not self.suspended_at end,
        function() self:reloadKeepingItem() end)
end

function XMBView:openAuthors(paths, exts)
    local function back(sub)
        return { title = "Volver", sub = sub, icon = "sub_back", action = function() self:popDrill() end }
    end
    local loader = function()
        local authors, pending = Library.byAuthor(Library.walk(paths, exts))
        local items = { back(pending > 0 and string.format("Leyendo datos de %d libros…", pending) or "Ver la lista") }
        for _, g in ipairs(authors) do
            table.insert(items, {
                title = g.author,
                sub = #g.files == 1 and "1 libro ›" or #g.files .. " libros ›",
                icon = "sub_folder",
                cover = g.files[1].filepath,
                action = function()
                    local books = function()
                        local files = {}
                        for _, f in ipairs(g.files) do
                            if util.fileExists(f.filepath) then table.insert(files, f) end
                        end
                        files = self:arrangeBooks(files, true)
                        table.insert(files, 1, back("Ver todos los autores"))
                        return files
                    end
                    self:pushDrill(g.author, books(), books)
                end,
            })
        end
        if #items == 1 and pending == 0 then
            table.insert(items, { title = "Sin libros", sub = "Los cómics no indican autor", icon = "sub_folder" })
        end
        return items
    end
    self:pushDrill("Autores", loader(), loader)
    self.drill_stack[#self.drill_stack].uses_index = true
    self:indexBooks(Library.walk(paths, exts))
end

-- Terminó el índice: recoloca la lista sin mover al usuario del libro en el que está
function XMBView:reloadKeepingItem()
    local drill = self.drill_stack[#self.drill_stack]
    if drill then
        self.categories[self.cat_index].items = nil
        if not drill.uses_index then return end
    end
    local current = self:getActiveItems()[self.item_index]
    self:refreshCurrentDrill()
    for i, it in ipairs(self:getActiveItems()) do
        if current and it.title == current.title and it.filepath == current.filepath then
            self.item_index = i
            break
        end
    end
    UIManager:setDirty(self, "ui")
end

function XMBView:buildLibraryTools(paths, exts)
    local function cycler(title, icon, key, list, labels, current)
        return {
            title = title,
            sub = labels[current] .. "  (toca para cambiar)",
            icon = icon,
            action = function()
                Library.cycle(key, list, current)
                self:refreshCurrentDrill()
                self:triggerRefresh()
            end,
        }
    end
    local grouping = Library.isGrouping()
    return {
        { title = "Volver", sub = "Ver la lista", icon = "sub_back", action = function() self:popDrill() end },
        {
            title = "Buscar…",
            sub = "Por título, autor o serie",
            icon = "ic_search",
            action = function() self:promptSearch(paths, exts) end,
        },
        cycler("Ordenar por", "ic_toc", Library.SORT_KEY, Library.SORTS, Library.SORT_LABELS, Library.getSort()),
        cycler("Mostrar", "ic_view", Library.FILTER_KEY, Library.FILTERS, Library.FILTER_LABELS, Library.getFilter()),
        {
            title = "Agrupar series",
            sub = grouping and "● Activado" or "○ Desactivado",
            icon = "cat_collections",
            action = function()
                G_reader_settings:saveSetting(Library.SERIES_KEY, not grouping)
                self:refreshCurrentDrill()
                self:triggerRefresh()
            end,
        },
    }
end

function XMBView:promptSearch(paths, exts)
    local InputDialog = require("ui/widget/inputdialog")
    local dialog
    dialog = InputDialog:new{
        title = "Buscar en la biblioteca",
        input_hint = "Título, autor o serie",
        buttons = { {
            { text = "Cancelar", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Buscar", is_enter_default = true, callback = function()
                local text = util.trim(dialog:getInputText())
                if text == "" then return end
                UIManager:close(dialog)
                local loader = function()
                    local found = Library.search(Library.walk(paths, exts), text)
                    Library.sortFiles(found)
                    table.insert(found, 1, { title = "Volver", sub = "Nueva búsqueda", icon = "sub_back", action = function() self:popDrill() end })
                    if #found == 1 then
                        table.insert(found, { title = "Sin resultados", sub = "«" .. text .. "»", icon = "ic_search" })
                    end
                    return found
                end
                self:pushDrill("«" .. text .. "»", loader(), loader)
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function XMBView:getCollections()
    local items = {}
    if not ReadCollection or not ReadCollection.coll then
        return {
            { title = "Colecciones no disponibles", sub = "Crea colecciones en KOReader", icon = "sub_folder" },
        }
    end

    local names = {}
    for coll_name, coll_data in pairs(ReadCollection.coll) do
        if type(coll_name) == "string" and type(coll_data) == "table" then
            table.insert(names, coll_name)
        end
    end
    table.sort(names, function(a, b) return a:lower() < b:lower() end)

    for _, coll_name in ipairs(names) do
        local coll_data = ReadCollection.coll[coll_name]
        local books = {}
        for k, entry in pairs(coll_data) do
            local fp = nil
            if type(entry) == "table" and type(entry.file) == "string" then
                fp = entry.file
            elseif type(k) == "string" and k ~= "settings" then
                fp = k
            end
            if fp and util.fileExists(fp) then
                local _, filename = util.splitFilePathName(fp)
                table.insert(books, {
                    title = filename:gsub("%.[^%.]+$", ""),
                    icon = "sub_book",
                    filepath = fp,
                })
            end
        end
        table.sort(books, function(a, b) return a.title:lower() < b.title:lower() end)

        local label = (coll_name == "favorites") and "Favoritos" or coll_name
        table.insert(items, {
            title = label,
            sub = string.format("%d %s", #books, #books == 1 and "libro" or "libros"),
            icon = "sub_folder",
            action = function()
                local sub_items = {
                    { title = "Volver", sub = "Volver a Colecciones", icon = "sub_back", action = function() self:popDrill() end },
                }
                for _, b in ipairs(books) do table.insert(sub_items, b) end
                if #books == 0 then
                    table.insert(sub_items, { title = "Colección vacía", sub = "Añade libros desde KOReader", icon = "sub_book" })
                end
                self:pushDrill(label, sub_items)
            end,
        })
    end

    if #items == 0 then
        table.insert(items, { title = "Sin colecciones", sub = "Marca favoritos o crea colecciones", icon = "sub_folder" })
    end
    return items
end

------------------------------------------------------------------------
-- Submenú "Actualización del sistema" (GitHub OTA estilo PSP Oficial!)
------------------------------------------------------------------------
function XMBView:buildSystemUpdateItems()
    local repo = EXMBUpdater.getRepo()
    local repo_sub = (repo ~= "") and ("github.com/" .. repo) or "Sin configurar (toca para añadir usuario/repo)"
    return {
        {
            title = "Volver",
            sub = "Volver a Configuración de KSP OS",
            icon = "sub_back",
            action = function() self:popDrill() end,
        },
        {
            title = "Buscar actualización (GitHub)",
            sub = "Comprueba, descarga e instala nueva versión ›",
            icon = "cat_network",
            action = function()
                EXMBUpdater.startUpdateCheck(self.plugin_path, self.theme.theme)
            end,
        },
        {
            title = "Configurar repositorio GitHub",
            sub = repo_sub,
            icon = "sub_setting",
            action = function()
                EXMBUpdater.promptConfigureRepo(function()
                    self:refreshCurrentDrill()
                    UIManager:setDirty(self, "ui")
                end)
            end,
        },
        {
            title = "Versión instalada: KSP OS v" .. EXMBUpdater.VERSION,
            sub = "Ver las novedades de esta versión ›",
            icon = "ic_info",
            action = function() EXMBUpdater.showNews(self.plugin_path) end,
        },
    }
end

------------------------------------------------------------------------
-- Submenú exclusivo "Configuración de KSP OS"
------------------------------------------------------------------------
function XMBView:buildKSPSettingsItems()
    local is_autostart = G_reader_settings:isTrue(EXMB_AUTOSTART_KEY)
    local notif_skin = EXMBSkin.isNotificationSkinEnabled()
    local sleep_skin = EXMBSkin.isScreensaverEnabled()
    local reader_skin = EXMBSkin.isReaderSkinEnabled()
    local repo = EXMBUpdater.getRepo()
    local function toggle(title, sub, icon, key)
        local on = G_reader_settings:nilOrTrue(key)
        return {
            title = title,
            sub = (on and "● Activado · " or "○ Desactivado · ") .. sub,
            icon = icon,
            action = function()
                G_reader_settings:saveSetting(key, not on)
                self:refreshCurrentDrill()
                self:triggerRefresh()
            end,
        }
    end

    local items = {
        {
            title = "Volver",
            sub = "Volver a Ajustes",
            icon = "sub_back",
            action = function() self:popDrill() end,
        },
        {
            title = "Actualización del sistema",
            sub = (repo ~= "") and ("GitHub: " .. repo .. " · v" .. EXMBUpdater.VERSION) or ("Configurar repo GitHub · v" .. EXMBUpdater.VERSION),
            icon = "cat_network",
            action = function()
                local loader = function() return self:buildSystemUpdateItems() end
                self:pushDrill("Actualización del sistema", loader(), loader)
            end,
        },
        {
            title = "Fondo de pantalla y tema",
            sub = (EXMBTheme.getCustomWallpaper() ~= "")
                and "Imagen personalizada (toca para cambiar)"
                or (self.theme:getLabel() .. " (toca para elegir fondo)"),
            icon = "ic_view",
            action = function()
                self:openWallpaperPicker()
            end,
        },
        {
            title = "Cambiar tema rápido",
            sub = self.theme:getLabel() .. " (Horizonte · Niebla · Clásico)",
            icon = "ic_tone",
            action = function()
                EXMBTheme.setCustomWallpaper("")
                local nxt = EXMBTheme.cycleTheme(self.theme.theme)
                self.theme:setTheme(nxt)
                self:refreshCurrentDrill()
                UIManager:setDirty(self, "full")
            end,
        },
        {
            title = "Menús PSP en lector y Meguru",
            sub = reader_skin and "● Activado (menú superior e inferior PSP)" or "○ Desactivado (menús nativos KOReader)",
            icon = "cat_reading",
            action = function()
                G_reader_settings:saveSetting(EXMBSkin.SKIN_READER_KEY, not reader_skin)
                self:refreshCurrentDrill()
                self:triggerRefresh()
            end,
        },
        {
            title = "Pantalla de reposo KSP OS",
            sub = sleep_skin and "● Activada (Vertical y Horizontal PSP)" or "○ Desactivada (salvapantallas de KOReader)",
            icon = "ic_view",
            action = function()
                G_reader_settings:saveSetting(EXMBSkin.SKIN_SLEEP_KEY, not sleep_skin)
                self:refreshCurrentDrill()
                self:triggerRefresh()
            end,
        },
        toggle("Reposo con tu lectura", "Portada, progreso y capítulo del último libro", "sub_book", EXMBSkin.SLEEP_BOOK_KEY),
        toggle("Fondo del libro", "La portada aparece tras la lista al detenerte", "ic_view", EXMBTheme.BACKDROP_KEY),
        {
            title = "Notificaciones y avisos estilo PSP",
            sub = notif_skin and "● Activado (abriendo libro, avisos MTP, alertas PSP)" or "○ Desactivado (avisos nativos KOReader)",
            icon = "ic_info",
            action = function()
                G_reader_settings:saveSetting(EXMBSkin.SKIN_NOTIF_KEY, not notif_skin)
                self:refreshCurrentDrill()
                self:triggerRefresh()
            end,
        },
        {
            title = "Abrir KSP OS al iniciar KOReader",
            sub = is_autostart and "● Activado" or "○ Desactivado",
            icon = "sub_setting",
            action = function()
                G_reader_settings:saveSetting(EXMB_AUTOSTART_KEY, not is_autostart)
                self:refreshCurrentDrill()
                self:triggerRefresh()
            end,
        },
        {
            title = "Rotar pantalla (Horizontal PSP / Vertical)",
            sub = (self.dimen.w > self.dimen.h) and "Actual: Horizontal PSP" or "Actual: Vertical",
            icon = "ic_rotate",
            action = function()
                UIManager:broadcastEvent(Event:new("SwapRotation"))
                UIManager:nextTick(function()
                    self:onScreenResize()
                    self:refreshCurrentDrill()
                end)
            end,
        },
        {
            title = "Refresco completo de pantalla",
            sub = Device:hasEinkScreen() and "Elimina ghosting E-Ink" or "Redibuja toda la interfaz",
            icon = "ic_tone",
            action = function()
                self.refresh_counter = 0
                UIManager:setDirty(self, "full")
            end,
        },
    }

    -- Arranque automático Upstart y pantalla de carga PSP: solo visible en Kindles compatibles
    if EXMBTheme.supportsKindleBootAutostart() then
        table.insert(items, {
            title = "Estilo de pantalla de carga (Boot PSP)",
            sub = (EXMBTheme.BOOT_STYLE_LABELS[EXMBTheme.getBootStyle()] or "Horizonte · Oscuro") .. " (toca para cambiar)",
            icon = "ic_view",
            action = function()
                EXMBTheme.cycleBootStyle(self.plugin_path)
                self:refreshCurrentDrill()
                self:triggerRefresh()
            end,
        })
        table.insert(items, {
            title = "Instalar arranque del Kindle en KOReader",
            sub = (lfs.attributes("/etc/upstart/koreader-autostart.conf", "mode") == "file" and lfs.attributes("/mnt/us/ENABLE_KOREADER_BOOT", "mode") == "file")
                and "● Ya instalado (toca para reinstalar)"
                or "○ No instalado (ejecuta instalar_arranque_koreader.sh)",
            icon = "sub_setting",
            action = function()
                self:runBootAutostartScript("instalar_arranque_koreader.sh", "Instalar arranque en KOReader", "¿Instalar el arranque automático para que el Kindle encienda directo en KOReader?")
            end,
        })
        table.insert(items, {
            title = "Desinstalar arranque del Kindle en KOReader",
            sub = "Ejecuta desinstalar_arranque_koreader.sh y restaura inicio normal",
            icon = "sub_back",
            action = function()
                self:runBootAutostartScript("desinstalar_arranque_koreader.sh", "Desinstalar arranque en KOReader", "¿Desinstalar el arranque automático de KOReader y restaurar el inicio normal del Kindle?")
            end,
        })
    end

    -- Conexión USB universal (KindleMTP en Kindle, USBMS nativo en Kobo/PocketBook/Cervantes)
    local has_mtp = self:findMenuItemByKey("kindlemtp") ~= nil
    local has_usbms = (self:findMenuItemByKey("usbms") ~= nil)
        or (self:findMenuItemByKey("mass_storage_actions") ~= nil)
        or (Device.canToggleMassStorage and Device:canToggleMassStorage())
    if has_mtp or has_usbms then
        table.insert(items, {
            title = has_mtp and "Conexión USB (KindleMTP)" or "Conexión USB (Almacenamiento)",
            sub = has_mtp and "Iniciar transferencia MTP por cable USB" or "Conectar almacenamiento masivo USB",
            icon = "cat_usb",
            action = function()
                local mtp = self:findMenuItemByKey("kindlemtp")
                if mtp then
                    if type(mtp.sub_item_table) == "table" and mtp.sub_item_table[1] and type(mtp.sub_item_table[1].callback) == "function" then
                        pcall(mtp.sub_item_table[1].callback, self:makeTouchMenuProxy())
                        return
                    elseif type(mtp.callback) == "function" then
                        pcall(mtp.callback, self:makeTouchMenuProxy())
                        return
                    end
                end
                local usbms = self:findMenuItemByKey("usbms") or self:findMenuItemByKey("mass_storage_actions")
                if usbms and type(usbms.callback) == "function" then
                    pcall(usbms.callback, self:makeTouchMenuProxy())
                    return
                end
                UIManager:broadcastEvent(Event:new("RequestUSBMS"))
            end,
        })
    end

    return items
end

------------------------------------------------------------------------
-- Categorías Ajustes (Configuración de KSP OS + Subdivisiones menú superior KOReader)
------------------------------------------------------------------------
local KOREADER_TOP_TABS_META = {
    ["appbar.filebrowser"] = {
        title = "Explorador de archivos",
        sub = "Modo de vista, filtros, orden, iniciar con ›",
        icon = "sub_folder",
    },
    ["appbar.settings"] = {
        title = "Ajustes de KOReader",
        sub = "Luz frontal, modo noche, red, pantalla, gestos, dispositivo ›",
        icon = "sub_setting",
    },
    ["appbar.tools"] = {
        title = "Herramientas y Plugins",
        sub = "Plugins, Calibre, estadísticas, parches, terminal ›",
        icon = "ic_tone",
    },
    ["appbar.search"] = {
        title = "Búsqueda y Diccionario",
        sub = "Diccionario, Wikipedia, buscar libros, catálogos OPDS ›",
        icon = "ic_search",
    },
    ["appbar.plus"] = {
        title = "Menú rápido (+)",
        sub = "Accesos personalizados de KOReader ›",
        icon = "ic_view",
    },
    ["appbar.menu"] = {
        title = "Menú principal y Salir",
        sub = "Historial, favoritos, ayuda, reiniciar, salir ›",
        icon = "ic_more",
    },
}

function XMBView:buildSettingsItems()
    local items = {
        -- Apartado dedicado exclusivamente a las configuraciones de KSP OS
        {
            title = "Configuración de KSP OS",
            sub = "Tema, fondo, reposo, menús PSP, OTA v" .. EXMBUpdater.VERSION .. " y USB ›",
            icon = "cat_settings",
            action = function()
                local loader = function() return self:buildKSPSettingsItems() end
                self:pushDrill("Configuración de KSP OS", loader(), loader)
            end,
        },
        {
            title = "Memory Stick",
            sub = "Espacio libre, carpetas y limpieza ›",
            icon = "sub_folder",
            action = function() Storage.open(self) end,
        },
    }

    -- Subdivisiones exactas del menú superior de KOReader en el mismo orden nativo
    local menu = self:ensureKOReaderMenu()
    if menu and type(menu.tab_item_table) == "table" then
        for idx, tab_data in ipairs(menu.tab_item_table) do
            if type(tab_data) == "table" and #tab_data > 0 then
                local meta = KOREADER_TOP_TABS_META[tab_data.icon or ""]
                local title = (meta and meta.title) or tab_data.name or ("Menú KOReader " .. tostring(idx))
                local sub = (meta and meta.sub) or "Abrir sección del menú superior ›"
                local icon = (meta and meta.icon) or "sub_folder"
                local captured_tab = tab_data
                local captured_title = title
                table.insert(items, {
                    title = captured_title,
                    sub = sub,
                    icon = icon,
                    action = function()
                        local loader = function()
                            return self:convertKOReaderMenuEntries(captured_tab, "Volver a Ajustes")
                        end
                        self:pushDrill(captured_title, loader(), loader)
                    end,
                })
            end
        end
    end

    table.insert(items, {
        title = "Volver al explorador nativo de KOReader",
        sub = "Cerrar vista KSP OS",
        icon = "sub_back",
        action = function()
            if self.onCloseXMB then self.onCloseXMB() end
        end,
    })
    return items
end

function XMBView:buildMangaItems(manga_dir)
    local items = {}
    -- Acceso directo a Rakuyomi si está instalado en KOReader
    local raku = self:findMenuItemByKey("rakuyomi")
    if raku then
        local conv = self:convertKOReaderMenuEntries({ raku }, nil)
        for _, it in ipairs(conv) do
            it.icon = "cat_manga"
            table.insert(items, it)
        end
    end
    local scanned = self:listBooks({ { manga_dir } }, MANGA_EXTS)
    table.insert(items, 1, table.remove(scanned, 1)) -- "Buscar y ordenar" siempre arriba
    for _, it in ipairs(scanned) do
        table.insert(items, it)
    end
    return items
end

function XMBView:buildNetworkItems()
    local items = {
        {
            title = "Buscar actualización de KSP OS (GitHub)",
            sub = "Versión instalada v" .. EXMBUpdater.VERSION,
            icon = "cat_network",
            action = function()
                EXMBUpdater.startUpdateCheck(self.plugin_path, self.theme.theme)
            end,
        },
    }

    local net_item = self:findMenuItemByKey("network")
    if net_item and type(net_item.sub_item_table) == "table" then
        for _, it in ipairs(self:convertKOReaderMenuEntries(net_item.sub_item_table, nil)) do
            table.insert(items, it)
        end
    else
        local wifi_on = false
        if NetworkMgr and NetworkMgr.isWifiOn then
            local ok, on = pcall(NetworkMgr.isWifiOn, NetworkMgr)
            if ok then wifi_on = on end
        end
        table.insert(items, {
            title = "Wi-Fi",
            sub = wifi_on and "● Wi-Fi activado" or "○ Wi-Fi desactivado",
            icon = "sub_setting",
            action = function()
                if NetworkMgr then
                    if wifi_on and NetworkMgr.toggleWifiOff then
                        pcall(NetworkMgr.toggleWifiOff, NetworkMgr, nil, true)
                    elseif NetworkMgr.toggleWifiOn then
                        pcall(NetworkMgr.toggleWifiOn, NetworkMgr, nil, false, true)
                    end
                end
                UIManager:scheduleIn(1, function()
                    self:refreshCurrentDrill()
                    UIManager:setDirty(self, "ui")
                end)
            end,
        })
    end

    for _, key in ipairs({ "kindlemtp", "opds", "rakuyomi", "calibre", "cloud_storage", "ssh" }) do
        local entry = self:findMenuItemByKey(key)
        if entry then
            for _, it in ipairs(self:convertKOReaderMenuEntries({ entry }, nil)) do
                local dup = false
                for _, existing in ipairs(items) do
                    if existing.title == it.title then dup = true; break end
                end
                if not dup then table.insert(items, it) end
            end
        end
    end
    return items
end

function XMBView:buildUnifiedLibraryItems()
    local dirs = { { self.books_dir, "Libros" } }
    if self.manga_dir ~= self.books_dir then table.insert(dirs, { self.manga_dir, "Manga" }) end
    return self:listBooks(dirs, ALL_EXTS)
end

function XMBView:runBootAutostartScript(script_name, header_txt, msg_txt)
    local p1 = self.plugin_path .. "/assets/scripts/" .. script_name
    local p2 = "/mnt/us/" .. script_name
    local target = (lfs.attributes(p1, "mode") == "file") and p1 or ((lfs.attributes(p2, "mode") == "file") and p2 or nil)
    if not target then
        local InfoMessage = require("ui/widget/infomessage")
        UIManager:show(InfoMessage:new{ text = "No se encontró el script: " .. script_name, timeout = 4 })
        return
    end
    UIManager:show(Dialogs.PSPConfirmDialog:new{
        plugin_path = self.plugin_path,
        theme_id = self.theme.theme,
        header = header_txt,
        message = msg_txt,
        ok_text = "Ejecutar",
        cancel_text = "Cancelar",
        onConfirm = function()
            local fh = io.popen('/bin/sh "' .. target .. '" 2>&1')
            local out = ""
            if fh then
                out = fh:read("*a") or ""
                fh:close()
            end
            out = out:gsub("^%s+", ""):gsub("%s+$", "")
            self:refreshCurrentDrill()
            UIManager:setDirty(self, "ui")
            local InfoMessage = require("ui/widget/infomessage")
            UIManager:show(InfoMessage:new{
                text = (out ~= "") and out or (header_txt .. ": completado."),
                timeout = 6,
            })
        end,
    })
end

function XMBView:confirmAndDeletePath(target_path, display_name, is_dir)
    if not target_path or target_path == "" then return end
    local kind = is_dir and "la carpeta y todo su contenido" or "este archivo"
    UIManager:show(Dialogs.PSPConfirmDialog:new{
        plugin_path = self.plugin_path,
        theme_id = self.theme.theme,
        header = is_dir and "Eliminar carpeta" or "Eliminar archivo",
        message = string.format("¿Deseas eliminar %s «%s» de forma permanente?", kind, tostring(display_name or target_path)),
        ok_text = "Sí, eliminar",
        cancel_text = "No, cancelar",
        onConfirm = function()
            if is_dir then
                pcall(ffiUtil.purgeDir, target_path)
            else
                pcall(os.remove, target_path)
                -- Eliminar también sidecar .sdr de KOReader y entrada del historial si existen
                local ok_sd, sdr = pcall(DocSettings.getSidecarDir, DocSettings, target_path)
                if ok_sd and sdr and lfs.attributes(sdr, "mode") == "directory" then
                    pcall(ffiUtil.purgeDir, sdr)
                end
                if ReadHistory and ReadHistory.removeItemByPath then
                    pcall(ReadHistory.removeItemByPath, ReadHistory, target_path)
                end
                self.theme:invalidateCoverCache(target_path)
            end
            self:refreshAfterMutation()
        end,
    })
end

function XMBView:refreshAfterMutation()
    local saved_cat = self.cat_index
    self:buildCategories()
    self.cat_index = math.max(1, math.min(saved_cat, #self.categories))
    self:refreshCurrentDrill()
    local items = self:getActiveItems()
    if self.item_index > #items then
        self.item_index = math.max(1, #items)
    end
    UIManager:setDirty(self, "full")
end

function XMBView:buildCategories()
    local root = EXMBTheme.getStorageRoot()
    local home_dir = G_reader_settings:readSetting("home_dir") or root
    self.books_dir = firstExistingDir({
        root .. "/Books", root .. "/books", root .. "/Libros", root .. "/eBooks",
        home_dir .. "/Books", home_dir .. "/books", home_dir,
        root .. "/documents", root,
    })
    self.manga_dir = firstExistingDir({
        root .. "/Mangas", root .. "/Manga", root .. "/mangas", root .. "/manga", root .. "/Comics",
        home_dir .. "/Mangas", home_dir .. "/Manga", home_dir, root,
    })
    self.files_dir = firstExistingDir({ root, home_dir })

    -- items se carga al entrar en cada categoría (getActiveItems), no las 8 al arrancar
    self.categories = {
        { id = "settings",    label = "Ajustes",     icon = "cat_settings",    refresh_fn = function() return self:buildSettingsItems() end },
        { id = "reading",     label = "Leyendo",     icon = "cat_reading",     refresh_fn = function() return self:getRecentBooks() end },
        { id = "library",     label = "Biblioteca",  icon = "cat_library",     refresh_fn = function() return self:buildUnifiedLibraryItems() end },
        { id = "books",       label = "Libros",      icon = "cat_books",       refresh_fn = function() return self:listBooks({ { self.books_dir } }, BOOK_EXTS) end },
        { id = "manga",       label = "Manga",       icon = "cat_manga",       refresh_fn = function() return self:buildMangaItems(self.manga_dir) end },
        { id = "files",       label = "Archivos",    icon = "sub_folder",      refresh_fn = function() return self:scanFolder(self.files_dir, nil, false) end },
        { id = "collections", label = "Colecciones", icon = "cat_collections", refresh_fn = function() return self:getCollections() end },
        { id = "notes",       label = "Notas",       icon = "cat_notes",       refresh_fn = function() return Notes.buildItems(self) end },
        { id = "network",     label = "Red",         icon = "cat_network",     refresh_fn = function() return self:buildNetworkItems() end },
    }
end

function XMBView:getActiveItems()
    if #self.drill_stack > 0 then
        return self.drill_stack[#self.drill_stack].items
    end
    local cat = self.categories[self.cat_index]
    if not cat.items then cat.items = cat.refresh_fn() end
    return cat.items
end

function XMBView:refreshCurrentDrill()
    if #self.drill_stack > 0 then
        local top = self.drill_stack[#self.drill_stack]
        if top.loader then
            top.items = top.loader()
            if self.item_index > #top.items then
                self.item_index = math.max(1, #top.items)
            end
        end
    else
        local cat = self.categories[self.cat_index]
        if cat and cat.refresh_fn then
            cat.items = cat.refresh_fn()
            if self.item_index > #cat.items then
                self.item_index = math.max(1, #cat.items)
            end
        end
    end
end

function XMBView:pushDrill(label, items, loader)
    table.insert(self.drill_stack, {
        label = label,
        items = items,
        loader = loader,
        saved_index = self.item_index,
    })
    self.item_index = (#items >= 2) and 2 or 1
    self:triggerRefresh()
end

function XMBView:popDrill()
    if #self.drill_stack == 0 then return end
    local popped = table.remove(self.drill_stack)
    self.item_index = popped.saved_index or 1
    self:refreshCurrentDrill()
    self:triggerRefresh()
end

function XMBView:triggerRefresh()
    self.last_input = os.time()
    self.backdrop = nil
    self:scheduleBackdrop()
    self.refresh_counter = self.refresh_counter + 1
    if self.refresh_counter >= 8 then
        self.refresh_counter = 0
        UIManager:setDirty(self, "full")
    else
        UIManager:setDirty(self, "ui")
    end
end

------------------------------------------------------------------------
-- Panel Lateral Derecho Oficial PSP (Ref capturas 03, 04, 05!)
-- Sin cajas pesadas: panel translúcido prerenderizado + sombra izquierda + subrayado blanco
------------------------------------------------------------------------
function XMBView:buildQuickItems()
    local items = self:getActiveItems()
    local cur_item = items[self.item_index]

    local powerd = Device:hasFrontlight() and Device:getPowerDevice() or nil
    local fl_on, fl_int, fl_warm = false, 0, 0
    if powerd then
        local ok_on, v_on = pcall(powerd.isFrontlightOn, powerd)
        if ok_on then fl_on = v_on end
        local ok_i, v_i = pcall(powerd.frontlightIntensity, powerd)
        if ok_i and v_i then fl_int = v_i end
        if Device:hasNaturalLight() and powerd.frontlightWarmth then
            local ok_w, v_w = pcall(powerd.frontlightWarmth, powerd)
            if ok_w and v_w then fl_warm = v_w end
        end
    end

    local wifi_on = false
    if NetworkMgr and NetworkMgr.isWifiOn then
        local ok_w, v_w = pcall(NetworkMgr.isWifiOn, NetworkMgr)
        if ok_w then wifi_on = v_w end
    end

    local night_on = G_reader_settings:isTrue("night_mode")
    local q = {}

    -- Si el ítem activo es un libro/manga/archivo/carpeta, mostrar acciones de archivo arriba (Ref captura 04!)
    if cur_item and cur_item.filepath then
        table.insert(q, {
            title = "Abrir",
            sub = cur_item.title,
            action = function()
                self.quick_open = false
                if self.onOpenBook then self.onOpenBook(cur_item.filepath) end
            end,
        })
        table.insert(q, {
            title = "Información",
            sub = "Ficha PSP, portada y sinopsis",
            action = function()
                self.quick_open = false
                UIManager:show(Dialogs.PSPBookInfoView:new{
                    plugin_path = self.plugin_path,
                    filepath = cur_item.filepath,
                    title = cur_item.title,
                    theme_id = self.theme.theme,
                    onRead = function(fp)
                        if self.onOpenBook then self.onOpenBook(fp) end
                    end,
                    onDelete = function(fp, ttl)
                        self:confirmAndDeletePath(fp, ttl, false)
                    end,
                })
            end,
        })
        if Library.isComic(cur_item.filepath) or self.categories[self.cat_index].id == "manga" then
            table.insert(q, {
                title = "Metadatos",
                sub = "Autor, géneros y sinopsis",
                action = function()
                    self.quick_open = false
                    Metadata.open(self, cur_item.filepath)
                end,
            })
        end
        table.insert(q, {
            title = "Eliminar archivo",
            sub = "Borra el libro y su .sdr",
            action = function()
                self.quick_open = false
                self:confirmAndDeletePath(cur_item.filepath, cur_item.title, false)
            end,
        })
    elseif cur_item and cur_item.any_filepath then
        table.insert(q, {
            title = "Eliminar archivo",
            sub = cur_item.title,
            action = function()
                self.quick_open = false
                self:confirmAndDeletePath(cur_item.any_filepath, cur_item.title, false)
            end,
        })
    elseif cur_item and cur_item.dirpath then
        table.insert(q, {
            title = "Eliminar carpeta",
            sub = cur_item.title,
            action = function()
                self.quick_open = false
                self:confirmAndDeletePath(cur_item.dirpath, cur_item.title, true)
            end,
        })
    end

    if Device:hasFrontlight() then
        local fl_sub = fl_on
            and (Device:hasNaturalLight() and string.format("Brillo %d · Calidez %d%%", fl_int, fl_warm) or string.format("Brillo %d", fl_int))
            or "Luz apagada"
        table.insert(q, {
            title = "Brillo, calidez y contraste",
            sub = fl_sub .. string.format(" · Contraste %d%%", EXMBTheme.getThemeContrast()),
            action = function()
                self.quick_open = false
                UIManager:show(Dialogs.PSPFrontlightView:new{
                    plugin_path = self.plugin_path,
                    theme_id = self.theme.theme,
                    onDone = function()
                        self.theme:setTheme(EXMBTheme.getSavedTheme())
                        self.categories[1].items = nil
                        self:refreshCurrentDrill()
                        UIManager:setDirty(self, "full")
                    end,
                })
            end,
        })
        table.insert(q, {
            title = "Luz frontal",
            sub = fl_on and "Activada" or "Desactivada",
            action = function()
                if powerd and powerd.toggleFrontlight then pcall(powerd.toggleFrontlight, powerd) end
                UIManager:setDirty(self, "ui")
            end,
        })
    else
        table.insert(q, {
            title = "Contraste del tema",
            sub = string.format("Contraste global %d%%", EXMBTheme.getThemeContrast()),
            action = function()
                self.quick_open = false
                UIManager:show(Dialogs.PSPFrontlightView:new{
                    plugin_path = self.plugin_path,
                    theme_id = self.theme.theme,
                    onDone = function()
                        UIManager:setDirty(self, "full")
                    end,
                })
            end,
        })
    end

    table.insert(q, {
        title = "Wi-Fi",
        sub = wifi_on and "Conectado" or "Desactivado",
        action = function()
            if NetworkMgr then
                local cb = function() UIManager:setDirty(self, "ui") end
                if wifi_on and NetworkMgr.toggleWifiOff then
                    pcall(NetworkMgr.toggleWifiOff, NetworkMgr, cb, true)
                elseif NetworkMgr.toggleWifiOn then
                    pcall(NetworkMgr.toggleWifiOn, NetworkMgr, cb, false, true)
                end
            end
            UIManager:scheduleIn(1, function() UIManager:setDirty(self, "ui") end)
        end,
    })

    table.insert(q, {
        title = "Modo Noche",
        sub = night_on and "Activado" or "Desactivado",
        action = function()
            UIManager:broadcastEvent(Event:new("ToggleNightMode"))
            UIManager:setDirty(self, "full")
        end,
    })

    table.insert(q, {
        title = "Fondo de pantalla",
        sub = (EXMBTheme.getCustomWallpaper() ~= "") and "Personalizado" or self.theme:getLabel(),
        action = function()
            self.quick_open = false
            self:openWallpaperPicker()
        end,
    })

    table.insert(q, {
        title = "Rotar pantalla",
        sub = (self.dimen.w > self.dimen.h) and "Horizontal › Vertical" or "Vertical › Horizontal",
        action = function()
            self.quick_open = false
            UIManager:broadcastEvent(Event:new("SwapRotation"))
            UIManager:nextTick(function()
                self:onScreenResize()
                self.categories[1].items = nil
                self:refreshCurrentDrill()
            end)
        end,
    })

    table.insert(q, {
        title = "Actualizar KSP OS",
        sub = "GitHub · v" .. EXMBUpdater.VERSION,
        action = function()
            self.quick_open = false
            EXMBUpdater.startUpdateCheck(self.plugin_path, self.theme.theme)
        end,
    })

    table.insert(q, {
        title = "Refresco completo",
        sub = "",
        action = function()
            self.quick_open = false
            self.refresh_counter = 0
            UIManager:setDirty(self, "full")
        end,
    })

    if Device:canSuspend() then
        table.insert(q, {
            title = "Suspender dispositivo",
            sub = "",
            action = function()
                self.quick_open = false
                UIManager:suspend()
            end,
        })
    end

    table.insert(q, {
        title = self:getExitSystemLabel(),
        sub = "Cerrar KOReader por completo",
        action = function()
            self.quick_open = false
            self:exitToKindle()
        end,
    })

    table.insert(q, {
        title = "KOReader nativo",
        sub = "Cerrar solo KSP OS",
        action = function()
            self.quick_open = false
            if self.onCloseXMB then self.onCloseXMB() end
        end,
    })

    return q
end

function XMBView:openWallpaperPicker()
    UIManager:show(Dialogs.PSPWallpaperPickerView:new{
        plugin_path = self.plugin_path,
        theme_id = self.theme.theme,
        onApplied = function(new_theme)
            self.theme:setTheme(new_theme)
            self.categories[1].items = nil
            self:refreshCurrentDrill()
            UIManager:setDirty(self, "full")
        end,
    })
end

function XMBView:paintBottomControls(bb, x, y, w, h)
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self.theme:getColors()
    local f = self.theme:getFonts(w, h)
    local margin_x = math.floor(w * 0.032)
    local margin_b = math.floor(h * 0.026)
    local by = y + h - margin_b

    -- 1. Botón inferior izquierdo: ○ Salir (cierra el plugin y vuelve a KOReader nativo)
    local exit_lbl = "○ Salir"
    local exit_w = RenderText:sizeUtf8Text(0, w, f.sub, exit_lbl, true).x
    local exit_x = x + margin_x
    self.theme:paintText(bb, exit_x, by, f.sub, exit_lbl, c.fg, nil, c.shadow)
    self.hit_exit_btn = {
        x1 = x,
        y1 = by - s(40),
        x2 = exit_x + exit_w + s(28),
        y2 = y + h,
    }

    -- 2. Botón inferior central: □ Fondo (selector de fondo de pantalla y tema PSP)
    local bg_lbl = "□ Fondo"
    local bg_w = RenderText:sizeUtf8Text(0, w, f.sub, bg_lbl, true).x
    local bg_x = x + math.floor((w - bg_w) / 2)
    self.theme:paintText(bb, bg_x, by, f.sub, bg_lbl, c.fg, nil, c.shadow)
    self.hit_bg_btn = {
        x1 = bg_x - s(28),
        y1 = by - s(40),
        x2 = bg_x + bg_w + s(28),
        y2 = y + h,
    }

    -- 3. Botón inferior derecho: △ Opciones (panel lateral rápido oficial PSP)
    local opt_lbl = "△ Opciones"
    local opt_w = RenderText:sizeUtf8Text(0, w, f.sub, opt_lbl, true).x
    local opt_x = x + w - opt_w - margin_x
    self.theme:paintText(bb, opt_x, by, f.sub, opt_lbl, c.fg, nil, c.shadow)
    self.hit_quick_btn = {
        x1 = opt_x - s(28),
        y1 = by - s(40),
        x2 = x + w,
        y2 = y + h,
    }
end

function XMBView:paintOfficialRightPanel(bb, x, y, w, h)
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self.theme:getColors()
    local f = self.theme:getFonts(w, h)
    local is_l = w > h

    local pw = math.floor(w * (is_l and 0.34 or 0.48))
    local px = x + w - pw
    self.quick_panel_x = px
    self.hit_quick_rows = {}

    -- Fondo translúcido + sombra izquierda Gaussiana 100% prerenderizada!
    self.theme:paintRightPanelBackdrop(bb, px, y, pw, h)

    local q_items = self:buildQuickItems()
    local pad_l = s(20)
    local max_tw = pw - pad_l * 2

    -- En vertical arrancamos un poco más arriba para mostrar todas las filas limpias sin amontonar
    local start_y = y + math.floor(h * (is_l and 0.14 or 0.22))
    local avail_h = (y + h - s(36)) - start_y
    -- La fila enfocada lleva subtítulo debajo: si no cabe en el paso normal, se le reserva su hueco
    local focus_h = s(52)
    local step = math.min(s(56), math.floor(avail_h / math.max(1, #q_items)))
    if step < focus_h then
        step = math.floor((avail_h - focus_h) / math.max(1, #q_items - 1))
    end
    local ry = start_y

    for idx, item in ipairs(q_items) do
        local act = (idx == self.quick_focus)
        local row_h = act and math.max(step, focus_h) or step
        self.theme:paintText(bb, px + pad_l, ry, act and f.item or f.cat, item.title, act and c.fg or c.dim, max_tw, c.shadow)
        if act then
            -- Firma oficial PSP: línea blanca fina bajo el ítem enfocado (captura 05!)
            bb:paintRect(px + pad_l, ry + s(7), pw - pad_l - s(14), math.max(2, s(1.8)), c.line)
            if item.sub and item.sub ~= "" then
                self.theme:paintText(bb, px + pad_l, ry + s(24), f.small, item.sub, c.sub, max_tw, c.shadow)
            end
        elseif item.sub and item.sub ~= "" and step >= s(46) then
            self.theme:paintText(bb, px + pad_l, ry + s(19), f.small, item.sub, c.dim, max_tw, c.shadow)
        end

        table.insert(self.hit_quick_rows, {
            idx = idx,
            y1 = ry - math.floor(step * 0.45),
            y2 = ry + row_h - math.floor(step * 0.45) - 1,
            action = item.action,
        })
        ry = ry + row_h
    end

    -- Triángulo blanco ▼ discreto al fondo (Ref captura 05)
    self.theme:paintScrollDownTriangle(bb, px + pad_l + s(8), y + h - s(22))
end

------------------------------------------------------------------------
-- Render principal del XMB (100% prerenderizado + fiel a capturas 01/02/05)
------------------------------------------------------------------------
function XMBView:paintTo(bb, x, y)
    local w, h = self.dimen.w, self.dimen.h
    local is_l = w > h
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self.theme:getColors()
    local f = self.theme:getFonts(w, h)

    self.hit_cats = {}
    self.hit_items = {}
    self.theme:resetCoverQueue() -- solo se extraen las portadas visibles ahora

    -- 1. Portada del libro de fondo u onda PSP 8-bit prerenderizada (classic / silver / paper)
    local covered = self.backdrop and self.backdrop == self:activeCover()
        and self.theme:paintBookBackdrop(bb, x, y, w, h, self.backdrop)
    if not covered then self.theme:paintWave(bb, x, y, w, h) end

    -- 2. Logo KSP OS arriba a la IZQUIERDA + reloj y batería PSP [|||] arriba a la DERECHA
    local logo_bottom = self.theme:paintKSPLogoTopLeft(bb, x, y, w)
    self.hit_status_bar = self.theme:paintStatusClock(bb, x, y, w, nil, y + s(40))

    -- 3. Eje Horizontal X (si el panel derecho está abierto, compactamos suavemente a la izquierda como en captura 05)
    local focal_x   = math.floor(w * (self.quick_open and 0.14 or (is_l and 0.225 or 0.24)))
    local axis_y    = math.floor(h * 0.273)
    local step_x    = math.floor(w * (is_l and 0.173 or 0.215))
    local cat_big   = s(is_l and 74 or 66)
    local cat_small = s(is_l and 60 or 52)

    for idx, cat in ipairs(self.categories) do
        local cx = focal_x + (idx - self.cat_index) * step_x
        if (not self.quick_open or idx == self.cat_index) and cx > -cat_big and cx < w + cat_big then
            local is_active = (idx == self.cat_index)
            local sz = is_active and cat_big or cat_small

            self.theme:paintIcon(bb, cx, axis_y, sz, cat.icon, is_active)

            table.insert(self.hit_cats, {
                idx = idx,
                x1 = cx - math.floor(step_x / 2),
                x2 = cx + math.floor(step_x / 2),
                y1 = axis_y - math.floor(cat_big / 2) - s(6),
                y2 = axis_y + cat_big + s(28),
            })

            if is_active then
                local label = cat.label
                if #self.drill_stack > 0 then
                    label = label .. " › " .. self.drill_stack[#self.drill_stack].label
                end
                local lw = RenderText:sizeUtf8Text(0, w, f.cat, label, true).x
                local lx = math.max(s(16), cx - math.floor(lw / 2))
                self.theme:paintText(bb, lx, axis_y + math.floor(sz / 2) + s(24), f.cat, label, c.fg, w - lx - s(16), c.shadow)
            end
        end
    end

    -- 4. Eje Vertical Y: si hay libros/mangas, muestra carátulas reales estilo menú de juegos PSP (ICON0)!
    local items   = self:getActiveItems()
    local has_covers = false
    for _, it in ipairs(items) do
        if it.filepath or it.cover then has_covers = true; break end
    end

    local focal_y  = math.floor(h * (is_l and 0.51 or 0.48))
    local step_y   = has_covers and s(is_l and 98 or 106) or s(is_l and 76 or 78)
    local prev_y   = has_covers and s(74) or s(56)
    local sub_big  = s(is_l and 50 or 46)
    local sub_sm   = s(is_l and 40 or 36)
    local cov_bw   = s(is_l and 62 or 66)
    local cov_bh   = math.floor(cov_bw * 1.40)
    local cov_sw   = s(is_l and 44 or 48)
    local cov_sh   = math.floor(cov_sw * 1.40)
    local icon_x   = self.quick_open and (focal_x + s(56)) or focal_x
    local lead_r   = has_covers and math.floor(cov_bw / 2) or math.floor(sub_big * 0.72)
    local tx       = icon_x + lead_r + s(18)
    local right_margin = math.floor(w * 0.018)

    -- Con el panel abierto, título y subrayado acaban donde empieza la sombra del panel
    local text_right = self.quick_open and math.floor(w * (is_l and 0.66 or 0.52)) - s(16) or w
    -- Límites reales: ni bajo el logo ni sobre los botones inferiores
    local prev_top = logo_bottom + s(4)
    local next_bot = h - math.floor(h * 0.026) - s(24)

    for idx = math.max(1, self.item_index - 3), #items do
        local item = items[idx]
        local cover = item.filepath or item.cover
        local diff = idx - self.item_index
        local half = math.floor(((cover and (diff == 0 and cov_bh or cov_sh)) or (diff == 0 and sub_big or sub_sm)) / 2)
        local iy
        if diff < 0 then
            iy = math.max(math.floor(h * 0.13), prev_top + half) + (diff + 1) * prev_y
        else
            iy = focal_y + diff * step_y
        end
        if diff > 0 and iy + half > next_bot then break end

        if (diff >= 0 or iy - half >= prev_top) and (not self.quick_open or diff == 0) then
            local is_active = (idx == self.item_index)

            if cover then
                -- Carátula real estilo PSP Game Menu (ICON0) con sombra prerenderizada y marco activo
                local cw = is_active and cov_bw or cov_sw
                local ch = is_active and cov_bh or cov_sh
                if is_active and (self.quick_open or #self.drill_stack > 0) then
                    self.theme:paintSublevelTriangle(bb, icon_x - math.floor(cw / 2) - s(18), iy)
                end
                self.theme:paintBookCoverCard(bb, icon_x, iy, cw, ch, cover, is_active)
            else
                local sz = is_active and sub_big or sub_sm
                if is_active and (self.quick_open or #self.drill_stack > 0) then
                    self.theme:paintSublevelTriangle(bb, icon_x - math.floor(sz / 2) - s(18), iy)
                end
                self.theme:paintIcon(bb, icon_x, iy, sz, item.icon, is_active)
            end

            local max_tw = text_right - tx - right_margin
            if is_active then
                self.theme:paintText(bb, tx, iy - s(8), f.title, item.title or "", c.fg, max_tw, c.shadow)

                local line_y = iy
                local line_h = math.max(2, s(2))
                if c.shadow then
                    bb:paintRect(tx, line_y + 2, max_tw, line_h, c.shadow_col)
                end
                bb:paintRect(tx, line_y, max_tw, line_h, c.line)

                local sub = self:getItemSub(item)
                if sub and sub ~= "" then
                    self.theme:paintText(bb, tx, iy + s(22), f.sub, sub, c.sub, max_tw, c.shadow)
                end
            else
                self.theme:paintText(bb, tx, iy + s(7), f.title, item.title or "", c.dim, max_tw, c.shadow)
            end

            table.insert(self.hit_items, {
                idx = idx,
                y1 = iy - math.floor(step_y / 2),
                y2 = iy + math.floor(step_y / 2),
            })
        end
    end

    -- 5. Barra inferior (○ Salir · □ Fondo · △ Opciones) o Panel Lateral Derecho Oficial
    if self.quick_open then
        self:paintOfficialRightPanel(bb, x, y, w, h)
    else
        self:paintBottomControls(bb, x, y, w, h)
    end

    -- 6. Aplicar curva de contraste global (0%..100%) a todo el tema KSP OS
    self.theme:applyContrast(bb)
end

------------------------------------------------------------------------
-- Interacción táctil: Tap, Swipe y Hold (mantener pulsado = △ Opciones!)
------------------------------------------------------------------------
function XMBView:activateCurrentItem()
    local items = self:getActiveItems()
    local item = items[self.item_index]
    if not item then return end
    if item.action then
        item.action()
    elseif item.filepath and self.onOpenBook then
        self.onOpenBook(item.filepath)
    end
end

function XMBView:switchCategory(new_idx)
    if new_idx < 1 or new_idx > #self.categories or new_idx == self.cat_index then return end
    self.categories[self.cat_index].items = nil
    self.cat_index = new_idx
    self.drill_stack = {}
    Library.stopIndexing()
    self:resetIndex()
    self:triggerRefresh()
end

function XMBView:onSwipe(arg, ges)
    local dir = ges.direction
    if self.quick_open then
        if dir == "east" then
            self.quick_open = false
            UIManager:setDirty(self, "ui")
        end
        return true
    end
    if dir == "west" then
        self:switchCategory(self.cat_index + 1)
        return true
    elseif dir == "east" then
        if #self.drill_stack > 0 then
            self:popDrill()
        else
            self:switchCategory(self.cat_index - 1)
        end
        return true
    elseif dir == "north" then
        local items = self:getActiveItems()
        if self.item_index < #items then
            self.item_index = self.item_index + 1
            self:triggerRefresh()
        end
        return true
    elseif dir == "south" then
        if self.item_index > 1 then
            self.item_index = self.item_index - 1
            self:triggerRefresh()
        end
        return true
    end
    return false
end

function XMBView:onTap(arg, ges)
    local tx, ty = ges.pos.x, ges.pos.y

    if self.quick_open then
        if tx < (self.quick_panel_x or 0) then
            self.quick_open = false
            UIManager:setDirty(self, "ui")
            return true
        end
        for _, row in ipairs(self.hit_quick_rows) do
            if ty >= row.y1 and ty <= row.y2 then
                self.quick_focus = row.idx
                if row.action then row.action() end
                return true
            end
        end
        return true
    end

    local eb = self.hit_exit_btn
    if eb and tx >= eb.x1 and tx <= eb.x2 and ty >= eb.y1 and ty <= eb.y2 then
        self:promptExitChoice()
        return true
    end

    local bb_btn = self.hit_bg_btn
    if bb_btn and tx >= bb_btn.x1 and tx <= bb_btn.x2 and ty >= bb_btn.y1 and ty <= bb_btn.y2 then
        self:openWallpaperPicker()
        return true
    end

    local qb = self.hit_quick_btn
    if qb and tx >= qb.x1 and tx <= qb.x2 and ty >= qb.y1 and ty <= qb.y2 then
        self.quick_focus = 1
        self.quick_open = true
        UIManager:setDirty(self, "ui")
        return true
    end

    local sb = self.hit_status_bar
    if sb and tx >= sb.x1 and tx <= sb.x2 and ty >= sb.y1 and ty <= sb.y2 then
        self.quick_focus = 1
        self.quick_open = true
        UIManager:setDirty(self, "ui")
        return true
    end

    for _, box in ipairs(self.hit_cats) do
        if tx >= box.x1 and tx <= box.x2 and ty >= box.y1 and ty <= box.y2 then
            self:switchCategory(box.idx)
            return true
        end
    end

    for _, row in ipairs(self.hit_items) do
        if ty >= row.y1 and ty <= row.y2 then
            if row.idx == self.item_index then
                self:activateCurrentItem()
            else
                self.item_index = row.idx
                self:triggerRefresh()
            end
            return true
        end
    end
    return true
end

function XMBView:onHold(arg, ges)
    if self.quick_open then
        self.refresh_counter = 0
        UIManager:setDirty(self, "full")
        return true
    end
    local ty = ges.pos.y
    for _, row in ipairs(self.hit_items) do
        if ty >= row.y1 and ty <= row.y2 then
            self.item_index = row.idx
            self.quick_focus = 1
            self.quick_open = true
            UIManager:setDirty(self, "ui")
            return true
        end
    end
    self.refresh_counter = 0
    UIManager:setDirty(self, "full")
    return true
end

return XMBView
