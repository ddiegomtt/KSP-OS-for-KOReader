-- Metadatos de manga desde MangaDex. El usuario elige la ficha y los campos; se guarda en los
-- metadatos personalizados de KOReader (custom_metadata.lua), así que el .cbz nunca se modifica.
local BookInfo = require("apps/filemanager/filemanagerbookinfo")
local DocSettings = require("docsettings")
local Event = require("ui/event")
local FileManager = require("apps/filemanager/filemanager")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local NetworkMgr = require("ui/network/manager")
local Notification = require("ui/widget/notification")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local json = require("json")
local util = require("util")

local Dialogs = require("exmb_dialogs")
local EXMBUpdater = require("exmb_updater")
local Library = require("exmb_library")

local Metadata = {}

local FIELDS = {
    { key = "series", label = "Serie" },
    { key = "authors", label = "Autor" },
    { key = "keywords", label = "Géneros" },
    { key = "description", label = "Sinopsis" },
}
local KEYS = { "series", "series_index", "authors", "keywords", "description" }

local STATUS = { ongoing = "En publicación", completed = "Terminado", hiatus = "En pausa", cancelled = "Cancelado" }
local KINDS = { ja = "Manga", ko = "Manhwa", zh = "Manhua", ["zh-hk"] = "Manhua" }
local GENRES = {
    ["Action"] = "Acción", ["Adventure"] = "Aventura", ["Comedy"] = "Comedia", ["Crime"] = "Crimen",
    ["Fantasy"] = "Fantasía", ["Historical"] = "Histórico", ["Horror"] = "Terror", ["Magical Girls"] = "Chicas mágicas",
    ["Medical"] = "Medicina", ["Mystery"] = "Misterio", ["Philosophical"] = "Filosófico", ["Psychological"] = "Psicológico",
    ["Sci-Fi"] = "Ciencia ficción", ["Slice of Life"] = "Vida cotidiana", ["Sports"] = "Deportes",
    ["Superhero"] = "Superhéroes", ["Thriller"] = "Suspense", ["Tragedy"] = "Tragedia",
}

------------------------------------------------------------------------
-- MangaDex
------------------------------------------------------------------------
-- Los campos vacíos llegan como null, "" o lista vacía
local function str(v)
    if type(v) == "number" then return tostring(v) end
    return type(v) == "string" and v:find("%S") and util.trim(v) or nil
end

local function tbl(v) return type(v) == "table" and v or {} end

local function cleanDescription(text)
    if not text then return end
    text = ("\n" .. text:gsub("\r", "")):gsub("\n%-%-%-.*$", "") -- tras la raya solo hay enlaces
    return str((text:gsub("%[([^%]]*)%]%([^%)]*%)", "%1"):gsub("%*%*", "")))
end

function Metadata.parse(body)
    local ok, res = pcall(json.decode, body)
    if not ok or type(res) ~= "table" or type(res.data) ~= "table" then return nil end
    local list = {}
    for _, entry in ipairs(res.data) do
        local at = tbl(tbl(entry).attributes)
        local names, langs = tbl(at.title), {}
        for _, alt in ipairs(tbl(at.altTitles)) do
            for lang, name in pairs(tbl(alt)) do langs[lang] = langs[lang] or str(name) end
        end
        local original = str(select(2, next(names))) -- casi siempre en letras latinas
        local title = str(names.en) or langs.en or original
        if title then
            local also = {}
            local function addName(name)
                if name and name ~= title and not util.arrayContains(also, name) then also[#also + 1] = name end
            end
            addName(langs.es)
            addName(langs["es-la"])
            addName(langs.en)
            addName(original)
            local authors, genres = {}, {}
            for _, rel in ipairs(tbl(entry.relationships)) do
                local name = (rel.type == "author" or rel.type == "artist") and str(tbl(rel.attributes).name)
                -- "Oda Eiichirou (尾田栄一郎)"
                name = name and name:gsub("%s*%([^%)]*[\128-\255][^%)]*%)$", "")
                if name and not util.arrayContains(authors, name) then authors[#authors + 1] = name end
            end
            for _, tag in ipairs(tbl(at.tags)) do
                local tat = tbl(tbl(tag).attributes)
                local name = tat.group == "genre" and str(tbl(tat.name).en)
                if name then genres[#genres + 1] = GENRES[name] or name end
            end
            table.sort(genres)
            local desc = tbl(at.description)
            local spanish = cleanDescription(str(desc.es) or str(desc["es-la"]))
            local description = spanish or cleanDescription(str(desc.en))
            list[#list + 1] = {
                title = title,
                also = table.concat(also, "  ·  "),
                year = str(at.year),
                kind = KINDS[at.originalLanguage],
                status = STATUS[at.status],
                volumes = at.lastVolume ~= "0" and str(at.lastVolume) or nil,
                foreign = description and not spanish,
                values = {
                    series = title,
                    authors = str(table.concat(authors, "\n")), -- KOReader separa autores y géneros por líneas
                    keywords = str(table.concat(genres, "\n")),
                    description = description,
                },
            }
        end
    end
    return list
end

function Metadata.url(text)
    return "https://api.mangadex.org/manga?limit=15&order%5Brelevance%5D=desc&includes%5B%5D=author&includes%5B%5D=artist&title="
        .. util.urlEncode(text)
end

------------------------------------------------------------------------
-- Lectura y escritura
------------------------------------------------------------------------
local function customProps(fp)
    local file = DocSettings:findCustomMetadataFile(fp)
    return file and DocSettings.openSettingsFile(file):readSetting("custom_props") or {}
end

local function getProps(fp)
    return BookInfo.getDocProps({ ui = {} }, fp)
end

local function currentValue(fp, props, key)
    return str(props[key]) or key == "series" and Library.seriesOf(fp) or nil
end

-- changes: { clave = valor }, o false para volver al dato del archivo. Devuelve si quedó guardado.
local function write(fp, props, changes)
    local fm = FileManager.instance
    local stats = fm and fm.statistics
    for _, key in ipairs(KEYS) do
        if changes[key] ~= nil then
            local file = DocSettings:findCustomMetadataFile(fp)
            BookInfo.setCustomMetadata({
                custom_doc_settings = file and DocSettings.openSettingsFile(file),
                updateBookInfo = function(_, _, book_props, _, old)
                    -- Estadísticas identifica el libro por su autor: sin avisarle, perdería el tiempo leído
                    if stats and DocSettings:hasSidecarFile(fp) then
                        pcall(stats.onBookMetadataChanged, stats, {
                            filepath = fp, doc_props = book_props, metadata_key_updated = key, metadata_value_old = old,
                        })
                    end
                end,
            }, fp, props, key, changes[key] or nil)
        end
    end
    Library.storeProps(fp, { getProps = function() return props end })
    UIManager:broadcastEvent(Event:new("InvalidateMetadataCache", fp))
    local saved = customProps(fp)
    for key, value in pairs(changes) do
        if saved[key] ~= (value or nil) then return false end
    end
    return true
end

-- modes[clave]: "add" solo rellena lo vacío, "replace" sustituye, "skip" no toca
function Metadata.changesFor(fp, props, values, modes)
    local changes = {}
    for _, field in ipairs(FIELDS) do
        local key = field.key
        local value, mode = values[key], modes[key]
        local current = currentValue(fp, props, key)
        if value and value ~= current and (mode == "replace" or mode == "add" and not current) then
            changes[key] = value
        end
    end
    if changes.series and not props.series_index then
        changes.series_index = select(2, Library.seriesOf(fp))
    end
    return changes
end

-- get_changes(fp, props) decide qué se escribe en cada tomo
local function run(files, get_changes, on_done)
    Trapper:wrap(function()
        local saved, failed = 0, 0
        for i, fp in ipairs(files) do
            if #files > 1 and not Trapper:info(string.format("Guardando tomo %d de %d…", i, #files)) then break end
            local ok, props = pcall(getProps, fp)
            local changes = ok and props and get_changes(fp, props)
            if not changes then
                failed = failed + 1
            elseif next(changes) ~= nil then
                local ok_w, done = pcall(write, fp, props, changes)
                if ok_w and done then saved = saved + 1 else failed = failed + 1 end
            end
        end
        Trapper:clear()
        Library.flush()
        UIManager:broadcastEvent(Event:new("BookMetadataChanged"))
        on_done()
        local text = saved == 0 and "No había nada que cambiar"
            or saved == 1 and "Metadatos guardados" or string.format("Metadatos guardados en %d tomos", saved)
        if failed > 0 then
            UIManager:show(InfoMessage:new{ text = string.format("No se pudieron guardar los metadatos de %d de %d.", failed, #files) })
        else
            UIManager:show(Notification:new{ text = text })
        end
    end)
end

------------------------------------------------------------------------
-- Pantallas
------------------------------------------------------------------------
local function oneLine(value)
    return (util.htmlToPlainTextIfHtml(tostring(value)):gsub("(%p)\n+", "%1 "):gsub("\n+", ", "):gsub("%s+", " "))
end

local function back(view, sub)
    return { title = "Volver", sub = sub, icon = "sub_back", action = function() view:popDrill() end }
end

local function confirm(view, header, message, ok_text, on_confirm)
    UIManager:show(Dialogs.PSPConfirmDialog:new{
        plugin_path = view.plugin_path,
        theme_id = view.theme.theme,
        header = header,
        message = message,
        ok_text = ok_text,
        onConfirm = on_confirm,
    })
end

-- Campo a campo: por defecto solo se rellena lo que falta
local function openFields(ctx, found)
    local view, modes = ctx.view, {}
    for _, field in ipairs(FIELDS) do modes[field.key] = "add" end
    local function apply(files)
        run(files, function(fp, props) return Metadata.changesFor(fp, props, found.values, modes) end, ctx.finish)
    end
    local loader = function()
        local items = { back(view, "Elegir otra ficha") }
        for _, field in ipairs(FIELDS) do
            local key = field.key
            local value, current = found.values[key], currentValue(ctx.fp, ctx.props, key)
            if value then
                local mode = modes[key]
                local keeps = current and mode ~= "replace"
                items[#items + 1] = {
                    title = field.label .. (keeps and " · se mantiene" or current and " · se cambia"
                        or mode == "add" and " · se añade" or " · no se añade"),
                    sub = (key == "description" and found.foreign and not keeps and "En inglés: " or "")
                        .. oneLine(keeps and current or value),
                    icon = "sub_setting",
                    action = function()
                        modes[key] = mode ~= "add" and "add" or current and "replace" or "skip"
                        view:refreshCurrentDrill()
                        UIManager:setDirty(view, "ui")
                    end,
                }
            end
        end
        items[#items + 1] = {
            title = "Aplicar a este tomo",
            sub = "Se puede deshacer; el archivo no cambia",
            icon = "sub_book",
            action = function() apply({ ctx.fp }) end,
        }
        if #ctx.files > 1 then
            items[#items + 1] = {
                title = string.format("Aplicar a los %d tomos", #ctx.files),
                sub = "Toda la serie de esta carpeta",
                icon = "sub_folder",
                action = function()
                    confirm(view, "Metadatos", string.format("¿Aplicar los datos de «%s» a los %d tomos de la serie?", found.title, #ctx.files),
                        "Sí, aplicar", function() apply(ctx.files) end)
                end,
            }
        end
        return items
    end
    view:pushDrill(found.title, loader(), loader)
end

local function openFound(ctx, found)
    local rows = {}
    local function add(label, value)
        if value and value ~= "" then rows[#rows + 1] = { label, oneLine(value) } end
    end
    add("También", found.also)
    add("Autor", found.values.authors)
    add("Tipo", found.kind)
    add("Año", found.year)
    add("Estado", found.status)
    add("Tomos", found.volumes)
    add("Géneros", found.values.keywords)
    local sheet
    sheet = Dialogs.PSPInfoView:new{
        plugin_path = ctx.view.plugin_path,
        theme_id = ctx.view.theme.theme,
        header = "¿Es este manga?",
        title = found.title,
        rows = rows,
        paragraphs = { found.values.description or "Sin sinopsis." },
        actions = {
            { label = "✕ Es este", cb = function() UIManager:close(sheet) openFields(ctx, found) end },
            { label = "○ Volver", cb = function() UIManager:close(sheet) end },
        },
    }
    UIManager:show(sheet, "flashui")
end

local function search(ctx, text)
    Trapper:wrap(function()
        local completed, body, err = Trapper:dismissableRunInSubprocess(function()
            local res, message = EXMBUpdater.fetchText(Metadata.url(text), { ["Accept"] = "application/json" })
            return res or false, message
        end, "Buscando en MangaDex…\nToca para cancelar")
        if not completed then return end
        local list = body and Metadata.parse(body)
        if not list then
            UIManager:show(InfoMessage:new{ text = "No se pudo consultar MangaDex.\n" .. (err or "Respuesta no válida.") })
            return
        end
        local view = ctx.view
        local items = { back(view, "Nueva búsqueda") }
        for _, found in ipairs(list) do
            local parts = {}
            for _, part in ipairs({ found.values.authors or false, found.year or false, found.kind or false, found.status or false }) do
                if part then parts[#parts + 1] = oneLine(part) end
            end
            items[#items + 1] = {
                title = found.title,
                sub = table.concat(parts, "  ·  "),
                icon = "sub_book",
                action = function() openFound(ctx, found) end,
            }
        end
        if #list == 0 then
            items[2] = { title = "Sin resultados", sub = "Prueba con el título original o en inglés", icon = "ic_search" }
        end
        view:pushDrill("«" .. text .. "»", items)
    end)
end

local function askSearch(ctx)
    local dialog
    dialog = InputDialog:new{
        title = "Buscar en MangaDex",
        input = currentValue(ctx.fp, ctx.props, "series") or ctx.props.display_title,
        input_hint = "Título del manga",
        buttons = { {
            { text = "Cancelar", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Buscar", is_enter_default = true, callback = function()
                local text = util.trim(dialog:getInputText())
                if text == "" then return end
                UIManager:close(dialog)
                NetworkMgr:runWhenOnline(function() search(ctx, text) end)
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

local function restore(ctx, files, message)
    confirm(ctx.view, "Restaurar metadatos", message, "Sí, restaurar", function()
        run(files, function(fp)
            local changes, custom = {}, customProps(fp)
            for _, key in ipairs(KEYS) do
                if custom[key] ~= nil then changes[key] = false end
            end
            return changes
        end, ctx.finish)
    end)
end

function Metadata.open(view, fp)
    local ok, props = pcall(getProps, fp)
    if not ok or not props then
        UIManager:show(InfoMessage:new{ text = "No se pudo leer este archivo." })
        return
    end
    local ctx = { view = view, fp = fp, props = props, files = Library.volumes(fp) }
    local depth = #view.drill_stack + 1
    function ctx.finish()
        ctx.props = getProps(fp)
        while #view.drill_stack > depth do view:popDrill() end
        view:refreshCurrentDrill()
        UIManager:setDirty(view, "ui")
    end
    local loader = function()
        local items = { back(view, props.display_title), {
            title = "Buscar en MangaDex",
            sub = "Tú eliges la ficha y qué datos usar",
            icon = "ic_search",
            action = function() askSearch(ctx) end,
        } }
        for _, field in ipairs(FIELDS) do
            local value = currentValue(fp, ctx.props, field.key)
            items[#items + 1] = { title = field.label .. (value and "" or " · sin datos"), sub = value and oneLine(value) or nil, icon = "ic_info" }
        end
        local custom = customProps(fp)
        for _, key in ipairs(KEYS) do
            if custom[key] ~= nil then
                items[#items + 1] = {
                    title = "Restaurar los datos originales",
                    sub = "Los que trae el archivo",
                    icon = "sub_setting",
                    action = function()
                        restore(ctx, { fp }, "¿Quitar los datos añadidos y volver a los que trae el archivo?")
                    end,
                }
                if #ctx.files > 1 then
                    items[#items + 1] = {
                        title = string.format("Restaurar los %d tomos", #ctx.files),
                        sub = "Toda la serie de esta carpeta",
                        icon = "sub_setting",
                        action = function()
                            restore(ctx, ctx.files, string.format("¿Quitar los datos añadidos a los %d tomos de la serie?", #ctx.files))
                        end,
                    }
                end
                break
            end
        end
        return items
    end
    view:pushDrill("Metadatos", loader(), loader)
end

return Metadata
