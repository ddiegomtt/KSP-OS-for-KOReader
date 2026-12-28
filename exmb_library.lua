-- Datos de la biblioteca: orden, filtros, series, tiempos de lectura e índice de metadatos
local BookInfo = require("apps/filemanager/filemanagerbookinfo")
local DataStorage = require("datastorage")
local DocSettings = require("docsettings")
local DocumentRegistry = require("document/documentregistry")
local LuaSettings = require("luasettings")
local ReadHistory = require("readhistory")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")

local ok_bl, BookList = pcall(require, "ui/widget/booklist")
if not ok_bl or not BookList.getBookInfo then BookList = nil end
local ok_u8, Utf8Proc = pcall(require, "ffi/utf8proc")

local Library = {
    SORT_KEY = "kspos_lib_sort",
    FILTER_KEY = "kspos_lib_filter",
    SERIES_KEY = "kspos_lib_series",
    SORTS = { "title", "author", "recent", "added" },
    SORT_LABELS = { title = "Título", author = "Autor", recent = "Última lectura", added = "Añadidos recientemente" },
    FILTERS = { "all", "new", "reading", "complete" },
    FILTER_LABELS = { all = "Todos", new = "Sin leer", reading = "Leyendo", complete = "Terminados" },
}

local COMIC_EXTS = { cbz = true, cbr = true, cb7 = true, cbt = true, meguru = true }
-- Carpetas del sistema: si la biblioteca cae en la raíz del dispositivo no hay libros en ellas
local SKIP_DIRS = { koreader = true, system = true, extensions = true, fonts = true, dictionaries = true, wallpapers = true, android = true }

local function readChoice(key, labels, default)
    local v = G_reader_settings:readSetting(key)
    return labels[v] and v or default
end

function Library.getSort() return readChoice(Library.SORT_KEY, Library.SORT_LABELS, "title") end
function Library.getFilter() return readChoice(Library.FILTER_KEY, Library.FILTER_LABELS, "all") end
function Library.isGrouping() return G_reader_settings:nilOrTrue(Library.SERIES_KEY) end

function Library.cycle(key, list, current)
    for i, v in ipairs(list) do
        if v == current then
            G_reader_settings:saveSetting(key, list[i % #list + 1])
            return
        end
    end
end

------------------------------------------------------------------------
-- Texto
------------------------------------------------------------------------
local ACCENTS = {
    ["á"] = "a", ["à"] = "a", ["ä"] = "a", ["â"] = "a", ["ã"] = "a", ["é"] = "e", ["è"] = "e", ["ë"] = "e", ["ê"] = "e",
    ["í"] = "i", ["ì"] = "i", ["ï"] = "i", ["î"] = "i", ["ó"] = "o", ["ò"] = "o", ["ö"] = "o", ["ô"] = "o", ["õ"] = "o",
    ["ú"] = "u", ["ù"] = "u", ["ü"] = "u", ["û"] = "u", ["ñ"] = "n", ["ç"] = "c",
}

-- Minúsculas sin acentos, para buscar y ordenar
function Library.fold(str)
    local ok, low = false, nil
    if ok_u8 then ok, low = pcall(Utf8Proc.lowercase, str) end
    low = ok and low or str:lower()
    return (low:gsub("[\195][\128-\191]", ACCENTS))
end

-- "Tomo 2" antes que "Tomo 10"
local function naturalKey(str)
    return (Library.fold(str):gsub("%d+", function(d) return ("0"):rep(12 - #d) .. d end))
end

local function baseName(path)
    local _, name = util.splitFilePathName(path)
    return (name:gsub("%.[^%.]+$", ""))
end

local function extOf(path)
    return (path:match("%.([^%.]+)$") or ""):lower()
end

function Library.formatDuration(seconds)
    local minutes = math.floor((seconds or 0) / 60 + 0.5)
    if minutes < 1 then return "menos de 1 min" end
    if minutes < 60 then return minutes .. " min" end
    return string.format("%d h %02d min", math.floor(minutes / 60), minutes % 60)
end

------------------------------------------------------------------------
-- Índice de metadatos (autor y serie), persistente: abrir cada libro es lento
------------------------------------------------------------------------
local index
local function marker() return DataStorage:getDataDir() .. "/cache/exmb_indexing" end

local function getIndex()
    if index then return index end
    index = LuaSettings:open(DataStorage:getDataDir() .. "/cache/exmb_library.lua")
    index.books = index:readSetting("books", {})
    -- Un libro que tumbó KOReader al abrirlo quedó anotado: no se vuelve a intentar
    local fh = io.open(marker(), "r")
    if fh then
        local fp = fh:read("*a")
        fh:close()
        os.remove(marker())
        if fp ~= "" then index.books[fp] = { m = lfs.attributes(fp, "modification") } end
    end
    return index
end

function Library.flush()
    if not index or not index.dirty then return end
    for fp in pairs(index.books) do
        if not util.fileExists(fp) then index.books[fp] = nil end
    end
    index.dirty = nil
    pcall(index.flush, index)
end

local function getMeta(fp)
    return getIndex().books[fp]
end

function Library.storeProps(fp, doc)
    local ok, props = pcall(doc.getProps, doc)
    -- Con lo que el usuario haya cambiado en KOReader o desde MangaDex
    props = BookInfo.extendProps(ok and type(props) == "table" and props or {}, fp)
    getIndex().books[fp] = {
        m = lfs.attributes(fp, "modification"),
        a = props.authors, -- varios autores: uno por línea
        s = props.series,
        n = tonumber(props.series_index),
    }
    index.dirty = true
end

-- Los cómics no llevan autor ni serie legibles: su serie sale del nombre de archivo
local function needsIndex(fp)
    if COMIC_EXTS[extOf(fp)] then return false end
    local meta = getMeta(fp)
    return not meta or meta.m ~= lfs.attributes(fp, "modification")
end

local index_run
function Library.stopIndexing()
    index_run = nil
    Library.flush()
end

-- Indexa de uno en uno y solo con la interfaz en reposo (idle_func). on_done: hubo datos nuevos.
function Library.startIndexing(files, idle_func, on_done)
    local queue = {}
    for _, f in ipairs(files) do
        if needsIndex(f.filepath) then table.insert(queue, f.filepath) end
    end
    index_run = nil
    if #queue == 0 then return end
    local run = {}
    index_run = run
    local pos = 0
    local function step()
        if index_run ~= run then return end
        if not idle_func() then
            UIManager:scheduleIn(1, step)
            return
        end
        pos = pos + 1
        local fp = queue[pos]
        if not fp then
            index_run = nil
            Library.flush()
            on_done()
            return
        end
        local fh = io.open(marker(), "w")
        if fh then fh:write(fp) fh:close() end
        local ok, doc = pcall(DocumentRegistry.openDocument, DocumentRegistry, fp)
        if ok and doc then
            local loaded = true
            if doc.loadDocument then
                local ok_l, res = pcall(doc.loadDocument, doc, false)
                loaded = ok_l and res
            end
            Library.storeProps(fp, loaded and doc or {})
            pcall(doc.close, doc)
        else
            Library.storeProps(fp, {})
        end
        os.remove(marker())
        UIManager:scheduleIn(0.1, step)
    end
    UIManager:scheduleIn(1, step)
end

------------------------------------------------------------------------
-- Series
------------------------------------------------------------------------
local NAME_PATTERNS = {
    "^(.-)[%s_%-,%.]*%f[%a][Vv]ol[%a]*%.?%s*(%d+%.?%d*)",
    "^(.-)[%s_%-,%.]*%f[%a][Tt]omo%s*(%d+%.?%d*)",
    "^(.-)[%s_%-,%.]*%f[%a][Cc]ap[%a]*%.?%s*(%d+%.?%d*)",
    "^(.-)[%s_%-,%.]*%f[%a][Vv](%d+)",
    "^(.-)[%s_%-,]*#%s*(%d+%.?%d*)",
    "^(.-)[%s_%-]+(%d+%.?%d*)$",
}

-- "Tomo 3.cbz" no dice de qué serie es: lo dice su carpeta
local GENERIC = { [""] = true, tomo = true, vol = true, volumen = true, volume = true, v = true, cap = true, capitulo = true, chapter = true, ch = true }

-- Devuelve nombre y número de serie, por metadatos o por nombre de archivo ("One Piece 03 (2004)")
function Library.seriesOf(fp)
    local meta = getMeta(fp)
    if meta and meta.s and meta.n then return meta.s, meta.n end
    local name = baseName(fp):gsub("%b()", ""):gsub("%b[]", ""):gsub("%s+$", "")
    for _, pat in ipairs(NAME_PATTERNS) do
        local series, num = name:match(pat)
        if series then
            series = series:gsub("_", " "):gsub("^%s+", "")
            if GENERIC[Library.fold(series):gsub("[%s%.]+$", "")] then
                series = fp:match("([^/]+)/[^/]+$") or name
            end
            return series, tonumber(num)
        end
    end
end

-- Libros por autor, ordenado por nombre y con "Sin autor" al final: { { author, files }, ... }.
-- Devuelve también cuántos faltan por leer. Los cómics no llevan autor legible y se omiten.
-- shortcut: los coautores indexados antes de la 2.2 siguen juntos ("A, B") hasta que cambie el archivo
function Library.byAuthor(files)
    local groups, list, unknown, pending = {}, {}, { author = "Sin autor", files = {} }, 0
    for _, f in ipairs(files) do
        local authors = (getMeta(f.filepath) or {}).a or ""
        if needsIndex(f.filepath) then
            pending = pending + 1
        elseif authors:find("%S") then
            local seen = {}
            for name in authors:gmatch("[^\n]+") do
                name = util.trim(name)
                local key = Library.fold(name)
                if key ~= "" and not seen[key] then
                    seen[key] = true
                    if not groups[key] then
                        groups[key] = { author = name, files = {}, key = key }
                        table.insert(list, groups[key])
                    end
                    table.insert(groups[key].files, f)
                end
            end
        elseif not COMIC_EXTS[extOf(f.filepath)] then
            table.insert(unknown.files, f)
        end
    end
    table.sort(list, function(a, b) return a.key < b.key end)
    if #unknown.files > 0 then table.insert(list, unknown) end
    return list, pending
end

-- Agrupa los archivos con serie común (mínimo 2). Conserva el orden de la primera aparición.
function Library.groupSeries(files)
    local groups, out = {}, {}
    for _, f in ipairs(files) do
        local series, num = Library.seriesOf(f.filepath)
        if series then
            local key = Library.fold(series)
            local g = groups[key]
            if not g then
                g = { series = series, files = {}, pos = #out + 1 }
                groups[key] = g
                table.insert(out, g)
            end
            f.series_num = num
            table.insert(g.files, f)
        else
            table.insert(out, f)
        end
    end
    for i, g in ipairs(out) do
        if g.files then
            if #g.files == 1 then
                out[i] = g.files[1]
            else
                table.sort(g.files, function(a, b)
                    if a.series_num ~= b.series_num then return a.series_num < b.series_num end
                    return a.title < b.title
                end)
            end
        end
    end
    return out
end

function Library.isComic(fp) return COMIC_EXTS[extOf(fp)] or false end

-- Tomos de la misma serie en la misma carpeta, por orden. Segundo valor: sus números
function Library.volumes(fp)
    local series, num = Library.seriesOf(fp)
    if not series then return { fp }, {} end
    local key = Library.fold(series)
    local dir = util.splitFilePathName(fp)
    dir = dir:gsub("/+$", "")
    local files, nums = { fp }, { [fp] = num }
    local ok, iter, dir_obj = pcall(lfs.dir, dir)
    if not ok then return files, nums end
    for name in iter, dir_obj do
        local full = dir .. "/" .. name
        if full ~= fp and name:sub(1, 1) ~= "." and lfs.attributes(full, "mode") == "file" and DocumentRegistry:hasProvider(full) then
            local s, n = Library.seriesOf(full)
            if s and Library.fold(s) == key then
                table.insert(files, full)
                nums[full] = n
            end
        end
    end
    table.sort(files, function(a, b)
        if nums[a] ~= nums[b] then return nums[a] < nums[b] end
        return a < b
    end)
    return files, nums
end

function Library.nextVolume(fp)
    local files, nums = Library.volumes(fp)
    for _, file in ipairs(files) do
        if nums[file] and nums[file] > nums[fp] then return file, baseName(file) end
    end
end

------------------------------------------------------------------------
-- Estado de lectura
------------------------------------------------------------------------
-- KOReader no actualiza su caché al marcar un libro como leído desde el lector
function Library.forgetStatus(fp)
    if BookList and BookList.resetBookInfoCache and fp then BookList.resetBookInfoCache(fp) end
end

-- "new" | "reading" | "complete", y progreso 0..1
function Library.getStatus(fp)
    local info
    if BookList then
        local ok, res = pcall(BookList.getBookInfo, fp)
        info = ok and res
    end
    if not info then
        if not DocSettings:hasSidecarFile(fp) then return "new" end
        local ds = DocSettings:open(fp)
        info = { been_opened = true, percent_finished = ds:readSetting("percent_finished"),
            status = (ds:readSetting("summary") or {}).status }
    end
    if not info.been_opened then return "new" end
    return info.status == "complete" and "complete" or "reading", info.percent_finished
end

local function lastReadTimes()
    local times = {}
    for _, entry in ipairs(ReadHistory.hist or {}) do
        if entry.file then times[entry.file] = entry.time end
    end
    return times
end

-- Tiempo total leído y restante según el plugin Estadísticas de KOReader
local function readTimes(md5, pct)
    local db = DataStorage:getSettingsDir() .. "/statistics.sqlite3"
    if type(md5) ~= "string" or not md5:match("^%x+$") or not util.fileExists(db) then return end
    local total, read_pages, pages
    pcall(function()
        local conn = require("lua-ljsqlite3/init").open(db, "ro")
        local ok, a, b, c = pcall(conn.rowexec, conn, string.format(
            "SELECT total_read_time, total_read_pages, pages FROM book WHERE md5 = '%s' ORDER BY last_open DESC LIMIT 1;", md5))
        conn:close()
        if ok then total, read_pages, pages = tonumber(a), tonumber(b), tonumber(c) end
    end)
    if not total or total <= 0 then return end
    local left
    if pages and read_pages and read_pages >= 3 and pct and pct < 1 then
        left = pages * (1 - pct) * total / read_pages
    end
    return total, left
end

function Library.getReadingInfo(fp)
    local info = { last = lastReadTimes()[fp] }
    info.status, info.pct = Library.getStatus(fp)
    if info.status ~= "new" then
        local ok, ds = pcall(DocSettings.open, DocSettings, fp)
        if ok and ds then
            info.total, info.left = readTimes(ds:readSetting("partial_md5_checksum"), info.pct)
            info.highlights = 0
            for _, a in ipairs(ds:readSetting("annotations") or {}) do
                if a.drawer then info.highlights = info.highlights + 1 end
            end
        end
    end
    return info
end

------------------------------------------------------------------------
-- Listados
------------------------------------------------------------------------
function Library.newItem(fp)
    return { title = baseName(fp), icon = "sub_book", filepath = fp, any_filepath = fp }
end

function Library.sortByTitle(items)
    for _, it in ipairs(items) do it.sort_key = naturalKey(it.title) end
    table.sort(items, function(a, b) return a.sort_key < b.sort_key end)
end

function Library.sortFiles(files)
    Library.sortByTitle(files)
    local by = Library.getSort()
    if by == "title" then return end
    local times = by == "recent" and lastReadTimes()
    for i, f in ipairs(files) do
        f.pos = i -- desempate por título
        if by == "author" then
            local author = (getMeta(f.filepath) or {}).a
            f.rank = author and naturalKey(author) or "\255"
        else
            f.rank = -((times and times[f.filepath]) or (not times and lfs.attributes(f.filepath, "modification")) or 0)
        end
    end
    table.sort(files, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        return a.pos < b.pos
    end)
end

-- Todos los libros bajo las carpetas dadas, subcarpetas incluidas
function Library.walk(dirs, exts)
    local files, seen = {}, {}
    local function scan(dir, depth)
        if seen[dir] then return end
        seen[dir] = true
        local ok, iter, dir_obj = pcall(lfs.dir, dir)
        if not ok then return end
        for name in iter, dir_obj do
            if name:sub(1, 1) ~= "." and not name:match("%.sdr$") then
                local full = dir .. "/" .. name
                local mode = lfs.attributes(full, "mode")
                if mode == "directory" then
                    if depth < 6 and not SKIP_DIRS[name:lower()] then scan(full, depth + 1) end
                elseif mode == "file" and exts[extOf(name)] and not seen[full] then
                    seen[full] = true
                    table.insert(files, Library.newItem(full))
                end
            end
        end
    end
    for _, dir in ipairs(dirs) do scan(dir, 1) end
    return files
end

function Library.search(files, text)
    local words, found = {}, {}
    for word in Library.fold(text):gmatch("%S+") do table.insert(words, word) end
    if #words == 0 then return found end
    for _, f in ipairs(files) do
        local meta = getMeta(f.filepath) or {}
        local hay = Library.fold(table.concat({ f.title, meta.a or "", meta.s or "" }, " "))
        local all = true
        for _, word in ipairs(words) do
            if not hay:find(word, 1, true) then all = false break end
        end
        if all then table.insert(found, f) end
    end
    return found
end

function Library.filter(files, wanted)
    if wanted == "all" then return files end
    local out = {}
    for _, f in ipairs(files) do
        if Library.getStatus(f.filepath) == wanted then table.insert(out, f) end
    end
    return out
end

return Library
