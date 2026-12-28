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
    end
    print(fails == 0 and "KSPOS TODO OK" or ("KSPOS " .. fails .. " FALLOS"))
    UIManager:quit(fails == 0 and 0 or 1)
end)
UIManager:scheduleIn(2, function()
    local ok, err = coroutine.resume(co)
    if not ok then print("KSPOS FAIL", err) UIManager:quit(1) end
end)
