-- Prueba de humo de KSP OS dentro de un KOReader de escritorio (emulador o AppImage).
-- Uso: copia este fichero a <koreader>/patches/2-kspos-smoke.lua con el plugin instalado,
-- exmb_autostart activado y algún .cbz/.pdf en la carpeta de Manga; abre KOReader y mira la consola.
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")
local Screen = Device.screen

local fails = 0
local co
local function wait(s)
    UIManager:scheduleIn(s, function()
        local ok, err = coroutine.resume(co)
        if not ok then print("KSPOS FAIL", err) UIManager:quit(1) end
    end)
    coroutine.yield()
end
local function check(ok, what)
    if not ok then fails = fails + 1 end
    print(ok and "KSPOS ok  " or "KSPOS FAIL", what)
end
local function gesture(ges, x, y, direction)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = ges, direction = direction, distance = 300, time = time.now(),
        pos = Geom:new{ x = math.floor(x), y = math.floor(y), w = 0, h = 0 },
    }))
    wait(0.2)
end
local function top()
    return UIManager._window_stack[#UIManager._window_stack].widget
end

co = coroutine.create(function()
    local W, H = Screen:getWidth(), Screen:getHeight()
    local view
    for _, win in ipairs(UIManager._window_stack) do
        if win.widget.categories then view = win.widget end
    end
    check(view ~= nil, "KSP OS abierto al arrancar")
    while top() ~= view do -- avisos de primer arranque de KOReader
        UIManager:close(top())
        wait(0.1)
    end

    local book
    for i, cat in ipairs(view.categories) do
        view:switchCategory(i)
        wait(1)
        if cat.id == "manga" then
            for _, item in ipairs(view:getActiveItems()) do book = book or item.filepath end
        end
        local bottom = view.hit_exit_btn.y1
        for _, row in ipairs(view.hit_items) do
            check((row.y1 + row.y2) / 2 < bottom, cat.label .. ": fila " .. row.idx .. " por encima de los botones")
        end
    end
    check(require("document/doccache").cache:used_size() == 0, "las portadas no dejan páginas en la DocCache")

    local Library = require("exmb_library")
    local function series(path)
        local name, num = Library.seriesOf(path)
        return name and name .. "#" .. num
    end
    check(series("/m/One Piece 03 (2004) [ES].cbz") == "One Piece#3", "serie: número al final")
    check(series("/m/Berserk Vol. 12.cbz") == "Berserk#12", "serie: Vol.")
    check(series("/m/Vagabond/Tomo 10.cbz") == "Vagabond#10", "serie: nombre de la carpeta")
    check(series("/m/Dune.epub") == nil, "sin serie")
    local files = {}
    for _, n in ipairs({ 10, 2, 1 }) do table.insert(files, Library.newItem("/m/Akira " .. n .. ".cbz")) end
    table.insert(files, Library.newItem("/m/Dune.epub"))
    local groups = Library.groupSeries(files)
    check(#groups == 2 and groups[1].files[3].title == "Akira 10", "tomos agrupados en orden numérico")

    -- Autores: uno por línea en los metadatos, sin distinguir mayúsculas ni acentos
    local function indexed(name, authors)
        local item = Library.newItem("/m/" .. name .. ".epub")
        Library.storeProps(item.filepath, { getProps = function() return { authors = authors } end })
        return item
    end
    local authors, pending = Library.byAuthor({
        indexed("Buenos presagios", "Terry Pratchett\nNeil Gaiman"), indexed("Mort", "TERRY PRATCHETT"),
        indexed("Lazarillo"), Library.newItem("/m/Akira 1.cbz"),
    })
    check(#authors == 3 and pending == 0 and authors[1].author == "Neil Gaiman" and #authors[2].files == 2
        and authors[3].author == "Sin autor" and #authors[3].files == 1, "libros agrupados por autor")

    if book then
        -- Portada de fondo en pantalla de grises (Kindle), y girada
        local Blitbuffer = require("ffi/blitbuffer")
        local function backdrop(rotation)
            local bb = Blitbuffer.new(rotation == 0 and 300 or 200, rotation == 0 and 200 or 300, Blitbuffer.TYPE_BB8)
            bb:setRotation(rotation)
            view.theme:paintBookBackdrop(bb, 0, 0, 300, 200, book)
            local sum = {}
            for i = 0, 9 do sum[i + 1] = bb:getPixel(i * 30, i * 20):getColor8().a end
            bb:free()
            return table.concat(sum, ",")
        end
        local base = backdrop(0)
        check(base:find("[1-9]") ~= nil, "fondo del libro en grises")
        check(backdrop(1) == base and backdrop(3) == base, "fondo del libro igual con la pantalla girada")
    end

    local function write(path, text)
        local fh = io.open(path, "w")
        fh:write(text)
        fh:close()
    end
    local Storage = package.loaded["exmb_storage"]
    local dir = require("datastorage"):getFullDataDir() .. "/cache/kspos_smoke"
    require("util").makePath(dir .. "/Libro.sdr")
    write(dir .. "/Libro.sdr/metadata.epub.lua", "return {}")
    write(dir .. "/libro.mobi", "")
    check(Storage.orphan(dir .. "/Libro.sdr", dir) == nil, "limpieza: el libro existe con otra extensión")
    os.remove(dir .. "/libro.mobi")
    local orphan = Storage.orphan(dir .. "/Libro.sdr", dir)
    check(orphan ~= nil, "limpieza: detecta los datos de un libro borrado")
    write(dir .. "/Libro.sdr/Libro.azw3f", "")
    check(not Storage.remove(orphan), "limpieza: no toca las notas propias de Kindle")
    os.remove(dir .. "/Libro.sdr/Libro.azw3f")
    check(Storage.remove(orphan) and not require("util").pathExists(dir .. "/Libro.sdr"), "limpieza: borra los datos")
    os.remove(dir)

    local Metadata = package.loaded["exmb_metadata"]
    local found = Metadata.parse([[{"data":[{"attributes":{"title":{"en":"Uno"},"altTitles":[{"es":"Un"}],"year":null,
        "description":{"en":"No","es":"Sí [a](http://b)\n---\nEnlaces"},"tags":[]},"relationships":[
        {"type":"author","attributes":{"name":"A"}},{"type":"artist","attributes":{"name":"B"}}]},{"attributes":{"title":{}}}]}]])
    check(#found == 1 and found[1].values.authors == "A\nB" and found[1].values.description == "Sí a", "metadatos: lee la ficha")
    check(Metadata.parse("<html>") == nil, "metadatos: respuesta no válida")
    local new = { series = "Serie", authors = "Nuevo" }
    local function changes(mode) return Metadata.changesFor("/x/Suelto.cbz", { authors = "Original" }, new, { series = "add", authors = mode }) end
    check(changes("add").authors == nil and changes("add").series == "Serie", "metadatos: por defecto solo rellena lo vacío")
    check(changes("replace").authors == "Nuevo", "metadatos: cambia lo que se pide")

    gesture("tap", 20, H - 20)
    check(top() ~= view, "Salir abre su diálogo")
    gesture("swipe", W / 2, H / 2, "east")
    check(top() == view, "deslizar descarta el diálogo sin salir de KSP OS")

    if book then
        view.onOpenBook(book)
        wait(2)
        gesture("tap", W / 2, H * 0.04)
        local ui = require("apps/reader/readerui").instance
        local menu, cfg = ui.menu.menu_container, ui.config.config_dialog
        check(menu and cfg and menu.panel_bottom <= cfg.scrim_y, "menús superior e inferior sin solaparse")
        gesture("tap", W / 2, (menu.panel_bottom + cfg.scrim_y) / 2)
        check(top() == ui, "tocar entre los paneles cierra ambos")

        -- Deslizar de verdad: KOReader abre con "pan" y al levantar el dedo llega además un "swipe"
        gesture("pan", W / 2, H * 0.03, "south")
        gesture("swipe", W / 2, H * 0.03, "south")
        check(ui.menu.menu_container and ui.config.config_dialog, "deslizar hacia abajo deja abierto el menú superior")
        gesture("swipe", W / 2, H * 0.1, "north")
        check(top() == ui, "deslizar hacia arriba lo cierra")

        -- Meguru 1.10+ crea su panel por su cuenta, sin pasar por ReaderConfig
        local own = require("ui/widget/configdialog"):new{
            ui = ui, document = ui.document, configurable = ui.document.configurable, config_options = ui.config.options,
        }
        check(own.onOpenNative ~= nil, "panel propio de un plugin con aspecto PSP")
        own.theme:free()
    end
    print(fails == 0 and "KSPOS TODO OK" or ("KSPOS " .. fails .. " FALLOS"))
    UIManager:quit(fails == 0 and 0 or 1)
end)
UIManager:scheduleIn(2, function()
    local ok, err = coroutine.resume(co)
    if not ok then print("KSPOS FAIL", err) UIManager:quit(1) end
end)
