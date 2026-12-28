-- Meguru (lector de manga): textos en español y ficha de información con estilo PSP
local GetText = require("gettext")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local util = require("util")

local Dialogs = require("exmb_dialogs")
local EXMBTheme = require("exmb_theme")

local Meguru = {}

local TEXTS = {
    -- Panel inferior
    ["Reading direction"] = "Sentido de lectura",
    ["Two pages"] = "Doble página",
    ["Pair offset"] = "Desfase de pares",
    ["Flexible gutter"] = "Margen central flexible",
    ["Panel view"] = "Vista de viñetas",
    ["Crop"] = "Recorte",
    ["Rotate wide pages"] = "Girar páginas anchas",
    ["Saturation"] = "Saturación",
    ["Derainbow"] = "Quitar irisado",
    ["No rotate"] = "Sin girar",
    ["Autorotate"] = "Giro automático",
    ["panel cut"] = "viñeta",
    ["pan & zoom"] = "recorrido",
    ["free view"] = "libre",
    ["Only a Meguru view can be a default."] = "Solo una vista de Meguru puede ser la predeterminada.",
    -- Ficha de información
    ["Volume"] = "Tomo",
    ["Author"] = "Autor",
    ["Catalog"] = "Catálogo",
    ["Book info"] = "Información del libro",
    ["Show in OPDS"] = "Ver en OPDS",
    ["%1 %"] = "%1 %",
    -- Menú
    ["Main folder for .meguru streams: %1"] = "Carpeta principal de los .meguru: %1",
    ["Subfolder per server"] = "Subcarpeta por servidor",
    ["Set Meguru as default reader for .cbz"] = "Usar Meguru como lector de .cbz",
    ["Covers for folders"] = "Portadas para carpetas",
    ["Read metadata from ComicInfo.xml"] = "Leer metadatos de ComicInfo.xml",
    ["Report reading progress to %1"] = "Enviar el progreso de lectura a %1",
    ["Remember settings for this folder"] = "Recordar ajustes de esta carpeta",
    ["Settings you change are remembered for every .cbz in this folder."] = "Los ajustes que cambies se recuerdan para todos los .cbz de esta carpeta.",
    ["Remember settings for this series"] = "Recordar ajustes de esta serie",
    ["Settings you change are remembered for the whole series."] = "Los ajustes que cambies se recuerdan para toda la serie.",
    ["Full refresh on every page turn"] = "Refresco completo en cada página",
    ["Open panels with"] = "Abrir viñetas con",
    ["Long press"] = "Pulsación larga",
    ["Two-finger tap"] = "Toque con dos dedos",
    ["Edge swipe gestures in panel views"] = "Gestos de borde en las viñetas",
    ["Exclude from reading statistics"] = "Excluir de las estadísticas de lectura",
    ["Takes effect on next book open"] = "Se aplica al abrir el próximo libro",
    ["Open next in series"] = "Abrir el siguiente de la serie",
    ["Open previous in series"] = "Abrir el anterior de la serie",
    ["Auto-open next in series"] = "Abrir el siguiente automáticamente",
    ["Automatically opens the next volume or chapter when you finish this one."] = "Abre el siguiente tomo o capítulo al terminar este.",
    ["auto-open on"] = "apertura automática activada",
    ["auto-open off"] = "apertura automática desactivada",
    ["Hide status bar"] = "Ocultar barra de estado",
    -- Avisos
    ["Rotate wide pages: off"] = "Girar páginas anchas: no",
    ["Rotate wide pages: right 90°"] = "Girar páginas anchas: 90° a la derecha",
    ["Rotate wide pages: left 90°"] = "Girar páginas anchas: 90° a la izquierda",
    ["Two pages: off"] = "Doble página: no",
    ["Two pages: in landscape"] = "Doble página: en horizontal",
    ["Two pages: always"] = "Doble página: siempre",
    ["Pair offset: from here"] = "Desfase de pares: desde aquí",
    ["Pair offset: off"] = "Desfase de pares: no",
    ["Flexible gutter: on"] = "Margen central flexible: sí",
    ["Flexible gutter: off"] = "Margen central flexible: no",
    ["Derainbow: on"] = "Quitar irisado: sí",
    ["Derainbow: off"] = "Quitar irisado: no",
    ["This book"] = "Este libro",
    ["this book"] = "este libro",
    ["The server"] = "El servidor",
    ["%1 has no next chapter."] = "%1 no tiene capítulo siguiente.",
    ["%1 has no previous chapter."] = "%1 no tiene capítulo anterior.",
    ["%1 has nothing unread."] = "%1 no tiene nada sin leer.",
    ["Start reading"] = "Empezar a leer",
    ["Retrying page…"] = "Reintentando la página…",
    ["Can't load this page"] = "No se puede cargar esta página",
    ["This page can't be rendered."] = "No se puede mostrar esta página.",
    ["This page is too large to render."] = "Esta página es demasiado grande para mostrarla.",
    ["Skipped page %1 — it can't be loaded."] = "Página %1 omitida: no se puede cargar.",
    ["Skipped pages %1 — they can't be loaded."] = "Páginas %1 omitidas: no se pueden cargar.",
    ["You're offline — connect to Wi-Fi to continue."] = "Sin conexión: conéctate al Wi-Fi para continuar.",
    ["You're offline right now.\nConnect to Wi-Fi and try again."] = "Ahora no hay conexión.\nConéctate al Wi-Fi e inténtalo de nuevo.",
    ["%1 returned an error (%2).\nTry again in a moment."] = "%1 devolvió un error (%2).\nInténtalo de nuevo en un momento.",
    ["%1 isn't responding.\nMake sure the server is running, then try again."] = "%1 no responde.\nComprueba que el servidor esté en marcha e inténtalo de nuevo.",
    ["This page can't be rendered.\nThe file may be damaged."] = "No se puede mostrar esta página.\nEl archivo puede estar dañado.",
    ["This page is too large to render.\nThere isn't enough memory to show it."] = "Esta página es demasiado grande.\nNo hay memoria suficiente para mostrarla.",
    ["Something went wrong loading this page.\nTry again in a moment."] = "Algo falló al cargar esta página.\nInténtalo de nuevo en un momento.",
}

local OFF_ON = { off = "no", on = "sí" }
local CONTEXT_TEXTS = {
    ["Reading direction"] = { ["left to right"] = "occidental", ["manga (right to left)"] = "manga (dcha. a izda.)" },
    ["Two pages"] = { off = "no", ["in landscape"] = "en horizontal", always = "siempre" },
    ["Pair offset"] = OFF_ON,
    ["Flexible gutter"] = OFF_ON,
    ["Derainbow"] = OFF_ON,
    ["Rotate wide pages"] = { off = "no" },
    ["Crop"] = { none = "ninguno", auto = "automático" },
    ["Panel view"] = { off = "no", ["panel cut"] = "viñeta", ["pan & zoom"] = "recorrido", ["free view"] = "libre" },
}

local function fillMissing(target, texts)
    for msgid, text in pairs(texts) do
        if target[msgid] == nil then target[msgid] = text end
    end
end

-- Meguru no trae idiomas: se completa el catálogo de KOReader. Hay que hacerlo al cargar KSP OS porque
-- Meguru, que se carga después, traduce algunas filas una sola vez.
-- shortcut: textos de la 1.10.1; los que cambien en otra versión saldrán en inglés hasta añadirlos aquí
function Meguru.addTranslations()
    if not tostring(GetText.current_lang):find("^es") then return end
    fillMissing(GetText.translation, TEXTS)
    for context, texts in pairs(CONTEXT_TEXTS) do
        GetText.context[context] = GetText.context[context] or {}
        fillMissing(GetText.context[context], texts)
    end
end

local function showInfo(plugin_path, fields)
    local page, total = tonumber(fields.page), tonumber(fields.total)
    local rows = {}
    local function add(label, value)
        value = value ~= nil and tostring(value):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "") or ""
        if value ~= "" then table.insert(rows, { label, value }) end
    end
    add("Serie", fields.series)
    add("Tomo", fields.volume)
    add("Autor", fields.authors)
    add("Idioma", fields.language)
    add("Servidor", fields.server)
    add("Catálogo", fields.catalog)

    local view
    local function closing(label, cb)
        return { label = label, cb = function() UIManager:close(view) if cb then cb() end end }
    end
    local actions = { closing("○ Volver") }
    if #tostring(fields.description or "") > 400 then -- la ficha solo enseña el principio
        table.insert(actions, 1, { label = "△ Sinopsis", cb = function()
            UIManager:show(TextViewer:new{ title = view.title, text = util.htmlToPlainTextIfHtml(tostring(fields.description)) })
        end })
    end
    if fields.show_goto then table.insert(actions, 1, closing("✕ Ir a página", fields.show_goto)) end
    if fields.show_in_opds then table.insert(actions, #actions, closing("□ Ver en OPDS", fields.show_in_opds)) end

    view = Dialogs.PSPInfoView:new{
        plugin_path = plugin_path,
        theme_id = EXMBTheme.getSavedTheme(),
        header = "Información",
        title = fields.title and fields.title ~= "" and fields.title or "Manga",
        ratio = page and total and total > 0 and math.min(1, page / total) or nil,
        progress = page and total and string.format("Página %d de %d", page, total),
        rows = rows,
        paragraphs = { fields.description },
        actions = actions,
    }
    UIManager:show(view, "flashui")
    return view
end

-- can_skin: función que dice si los menús PSP del lector están activados
function Meguru.skinInfo(plugin_path, can_skin)
    local Info = package.loaded["meguru/ui/info"]
    if type(Info) ~= "table" or type(Info.show) ~= "function" or Info._ksp_skinned then return end
    Info._ksp_skinned = true
    local orig_show = Info.show
    Info.show = function(fields)
        if type(fields) == "table" and can_skin() then
            local ok, view = pcall(showInfo, plugin_path, fields)
            if ok then return view end
        end
        return orig_show(fields)
    end
end

return Meguru
