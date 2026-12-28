-- Memory Stick: espacio libre, tamaño de cada carpeta y datos de libros que ya no están
local DataStorage = require("datastorage")
local Dialogs = require("exmb_dialogs")
local DocSettings = require("docsettings")
local EXMBTheme = require("exmb_theme")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local time = require("ui/time")
local util = require("util")

local Storage = {}

-- Aquí KOReader guarda los .sdr lejos de su libro: vistos como una carpeta más parecerían huérfanos
local DATA_DIRS = { docsettings = true, hashdocsettings = true }

local size = util.getFriendlySize

local function listDir(dir)
    local names = {}
    local ok, iter, obj = pcall(lfs.dir, dir)
    if ok then
        for name in iter, obj do
            if name ~= "." and name ~= ".." then table.insert(names, name) end
        end
    end
    return names
end

-- Ficheros que KOReader escribe dentro de un .sdr
local function isOurs(name)
    return name:match("^metadata%.[^%.]+%.lua$") or name:match("^metadata%.[^%.]+%.lua%.old$")
        or name == "custom_metadata.lua" or name == "custom_metadata.lua.old" or name:match("^cover%.%a+$")
end

-- Datos de KOReader en un .sdr cuyo libro ya no existe, o nil. Ante la duda no es huérfano: Kindle guarda
-- también sus notas en carpetas .sdr, y cualquier archivo con el mismo nombre cuenta como el libro.
-- book_dir: carpeta donde estaría el libro
function Storage.orphan(sdr, book_dir)
    local item = { sdr = sdr, book_dir = book_dir, files = {}, size = 0 }
    if lfs.attributes(book_dir, "mode") ~= "directory" then return end
    local stem = sdr:match("([^/]+)%.sdr$")
    for _, name in ipairs(listDir(sdr)) do
        if not isOurs(name) then return end
        local path = sdr .. "/" .. name
        table.insert(item.files, path)
        item.size = item.size + (lfs.attributes(path, "size") or 0)
        local ext = name:match("^metadata%.(.+)%.lua$")
        if ext then
            if util.fileExists(book_dir .. "/" .. stem .. "." .. ext) then return end -- lo normal, sin listar la carpeta
            item.metadata = path
        end
    end
    if not item.metadata then return end
    local low = stem:lower()
    for _, name in ipairs(listDir(book_dir)) do
        name = name:lower()
        if name == low or (name:match("(.*)%.") == low and name ~= low .. ".sdr") then return end
    end
    item.title = stem
    return item
end

-- Se vuelve a comprobar justo antes de borrar: el libro pudo volver por USB mientras tanto
function Storage.remove(item)
    local now = Storage.orphan(item.sdr, item.book_dir)
    if not now then return false end
    for _, path in ipairs(now.files) do os.remove(path) end
    DocSettings.removeSidecarDir(now.sdr) -- solo borra carpetas vacías
    return true
end

-- Recorre root sin bloquear la interfaz mientras alive() sea cierto.
-- on_done(res): folders = { [nombre] = bytes }, loose, orphans, covers y covers_size.
-- shortcut: los datos guardados por hash no se limpian, hará falta buscar el libro por contenido si alguien usa ese modo
function Storage.scan(root, alive, on_done)
    local docsettings = DataStorage:getFullDataDir() .. "/docsettings"
    local res = { folders = {}, orphans = {}, covers = {}, covers_size = 0 }
    local live_covers = {}
    local slice = time.now()

    local function breathe()
        if time.now() - slice > time.ms(80) then coroutine.yield() slice = time.now() end
    end
    local function walk(dir, find_orphans)
        local total = 0
        for _, name in ipairs(listDir(dir)) do
            breathe()
            local path = dir .. "/" .. name
            local attr = lfs.symlinkattributes(path) or {}
            if attr.mode == "file" then
                total = total + attr.size
                if find_orphans then live_covers[EXMBTheme.coverCachePath(path)] = true end
            elseif attr.mode == "directory" then
                if find_orphans and name:match("%.sdr$") then
                    res.orphans[#res.orphans + 1] = Storage.orphan(path, dir)
                end
                total = total + walk(path, find_orphans and name:sub(1, 1) ~= "." and not DATA_DIRS[name])
            end
        end
        return total
    end
    -- Modo "docsettings": la ruta del libro se repite dentro de esa carpeta
    local function walkDocSettings(dir)
        for _, name in ipairs(listDir(dir)) do
            breathe()
            local path = dir .. "/" .. name
            if name:match("%.sdr$") then
                local book_dir = dir:sub(#docsettings + 1)
                -- Fuera de root puede ser una tarjeta sin montar
                if (book_dir .. "/"):sub(1, #root + 1) == root .. "/" then
                    res.orphans[#res.orphans + 1] = Storage.orphan(path, book_dir)
                end
            elseif lfs.symlinkattributes(path, "mode") == "directory" then
                walkDocSettings(path)
            end
        end
    end

    local co = coroutine.create(function()
        local loose = 0
        for _, name in ipairs(listDir(root)) do
            local path = root .. "/" .. name
            local attr = lfs.symlinkattributes(path) or {}
            if attr.mode == "directory" then
                if name:match("%.sdr$") then res.orphans[#res.orphans + 1] = Storage.orphan(path, root) end
                res.folders[name] = walk(path, name:sub(1, 1) ~= "." and not DATA_DIRS[name])
            elseif attr.mode == "file" then
                loose = loose + attr.size
                live_covers[EXMBTheme.coverCachePath(path)] = true
            end
        end
        res.loose = loose
        walkDocSettings(docsettings)
        local cache = EXMBTheme.coverCachePath(""):match("^(.*)/")
        for _, name in ipairs(listDir(cache)) do
            local path = cache .. "/" .. name
            if name:match("%.png$") and not live_covers[path] then
                table.insert(res.covers, path)
                res.covers_size = res.covers_size + (lfs.attributes(path, "size") or 0)
            end
        end
    end)
    local function step()
        if not alive() then return end
        slice = time.now()
        local ok, err = coroutine.resume(co)
        if not ok then
            require("logger").warn("KSP OS: Memory Stick:", err)
            res.failed = true
        end
        if coroutine.status(co) == "dead" then return on_done(res) end
        UIManager:scheduleIn(0.02, step)
    end
    UIManager:scheduleIn(0.1, step)
end

------------------------------------------------------------------------
-- Menú XMB
------------------------------------------------------------------------
local function plural(n, one, many) return n == 1 and "1 " .. one or n .. " " .. many end

local function confirmClean(view, items, covers, on_done)
    local msg = #items > 0
        and string.format("Se borrarán el progreso, las notas y los subrayados de %s. No se puede deshacer.",
            #items == 1 and "«" .. items[1].title .. "»" or #items .. " libros que ya no están")
        or "Se borrarán las portadas guardadas de libros que ya no están."
    UIManager:show(Dialogs.PSPConfirmDialog:new{
        plugin_path = view.plugin_path,
        theme_id = view.theme.theme,
        header = "Datos de libros borrados",
        message = msg,
        ok_text = "Sí, eliminar",
        cancel_text = "No, cancelar",
        onConfirm = function()
            for _, item in ipairs(items) do Storage.remove(item) end
            for _, path in ipairs(covers) do os.remove(path) end
            on_done()
        end,
    })
end

-- Subrayados que se perderían: decide si merece la pena conservar los datos
local function describe(item)
    local data = DocSettings.openSettingsFile(item.metadata).data
    local marks = 0
    for _, a in ipairs(type(data.annotations) == "table" and data.annotations or {}) do
        if a.drawer then marks = marks + 1 end
    end
    return (marks > 0 and plural(marks, "subrayado", "subrayados") .. "  ·  " or "") .. size(item.size)
end

local function back(view, sub)
    return { title = "Volver", sub = sub, icon = "sub_back", action = function() view:popDrill() end }
end

local function openOrphans(view, res, rescan)
    for _, item in ipairs(res.orphans) do item.sub = describe(item) end
    local loader = function()
        local items = { back(view, "Memory Stick") }
        local total = res.covers_size
        for _, item in ipairs(res.orphans) do total = total + item.size end
        if #res.orphans + #res.covers == 0 then
            table.insert(items, { title = "Nada que limpiar", sub = "Todos los datos son de libros que tienes", icon = "sub_folder" })
            return items
        end
        table.insert(items, {
            title = "Limpiar todo",
            sub = string.format("%s y %s  ·  %s", plural(#res.orphans, "libro", "libros"),
                plural(#res.covers, "portada", "portadas"), size(total)),
            icon = "sub_setting",
            action = function()
                confirmClean(view, res.orphans, res.covers, function()
                    res.orphans, res.covers, res.covers_size = {}, {}, 0
                    rescan()
                    view:refreshAfterMutation()
                end)
            end,
        })
        for i, item in ipairs(res.orphans) do
            table.insert(items, {
                title = item.title,
                sub = item.sub,
                icon = "sub_book",
                action = function()
                    confirmClean(view, { item }, {}, function()
                        table.remove(res.orphans, i)
                        rescan()
                        view:refreshAfterMutation()
                    end)
                end,
            })
        end
        return items
    end
    view:pushDrill("Datos de libros borrados", loader(), loader)
end

function Storage.open(view)
    local root = EXMBTheme.getStorageRoot()
    local res, run, drill
    local function rescan()
        local this = {}
        run = this
        Storage.scan(root, function()
            return run == this and UIManager:isWidgetShown(view) and util.arrayContains(view.drill_stack, drill)
        end, function(found)
            res = found
            if view.drill_stack[#view.drill_stack] == drill then view:reloadKeepingItem() end
        end)
    end
    local loader = function()
        local items = { back(view, "Ajustes") }
        local disk = util.diskUsage(root)
        table.insert(items, {
            title = disk.available and size(disk.available) .. " libres" or "Espacio libre desconocido",
            sub = disk.total and disk.total > 0 and string.format("%s en uso de %s (%d %%)",
                size(disk.total - disk.available), size(disk.total), (disk.total - disk.available) * 100 / disk.total + 0.5) or root,
            icon = "sub_folder",
        })
        if not res then
            table.insert(items, { title = "Midiendo carpetas…", sub = "Puedes seguir usando el menú", icon = "ic_info" })
            return items
        end
        if res.failed then
            table.insert(items, { title = "No se pudo medir la memoria", sub = root, icon = "ic_info" })
            return items
        end
        local total = res.covers_size
        for _, item in ipairs(res.orphans) do total = total + item.size end
        table.insert(items, {
            title = "Datos de libros borrados",
            sub = #res.orphans + #res.covers == 0 and "Nada que limpiar"
                or string.format("%s  ·  %s ›", plural(#res.orphans, "libro", "libros"), size(total)),
            icon = "sub_setting",
            action = function() openOrphans(view, res, rescan) end,
        })
        local folders, other = {}, res.loose
        for name, bytes in pairs(res.folders) do
            if name:sub(1, 1) == "." or name:match("%.sdr$") then
                other = other + bytes
            else
                table.insert(folders, { title = name, bytes = bytes })
            end
        end
        table.sort(folders, function(a, b) return a.bytes > b.bytes end)
        for _, f in ipairs(folders) do
            local path = root .. "/" .. f.title
            -- Sin dirpath: △ ofrecería borrar carpetas del sistema como koreader
            table.insert(items, {
                title = f.title,
                sub = size(f.bytes) .. " ›",
                icon = "sub_folder",
                action = function()
                    local files = function() return view:scanFolder(path, nil, true) end
                    view:pushDrill(f.title, files(), files)
                end,
            })
        end
        if other > 0 then
            table.insert(items, { title = "Otros archivos", sub = size(other), icon = "sub_folder" })
        end
        return items
    end
    view:pushDrill("Memory Stick", loader(), loader)
    drill = view.drill_stack[#view.drill_stack]
    drill.uses_index = true
    rescan()
end

return Storage
