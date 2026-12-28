-- Meguru (lector de manga): textos en español y ficha de información con estilo PSP
local BookInfo = require("apps/filemanager/filemanagerbookinfo")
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
    -- _meta.lua
    ["Turns OPDS-PSE page streams (Kavita, Suwayomi, Komga, Maki) into\nordinary KOReader books: a small marker file stands in for the book, so it lands\nin History and keeps normal reading progress, while pages are fetched one at a\ntime over HTTP — no CBZ/ZIP is ever downloaded.\n\nThe marker carries the identity of the book and of its series, and nothing else\nis stored: no database, no page cache. What comes next in a series is read from\nthe server's own chapter list when you ask for it."] = "Convierte los flujos de páginas OPDS-PSE (Kavita, Suwayomi, Komga, Maki) en\nlibros normales de KOReader: un pequeño archivo marcador hace de libro, así que aparece\nen el Historial y guarda su progreso de lectura, mientras las páginas se piden de una\nen una por HTTP. Nunca se descarga ningún CBZ/ZIP.\n\nEl marcador guarda la identidad del libro y de su serie, y nada más:\nni base de datos ni caché de páginas. Lo que sigue en una serie se lee de\nla lista de capítulos del servidor cuando lo pides.",
    -- meguru/bookshelf.lua
    ["Meguru this series"] = "Leer la serie en Meguru",
    ["could not open “%1” in Meguru."] = "No se pudo abrir «%1» en Meguru.",
    ["no catalog entry with this title in settings/opds.lua: %1"] = "No hay ninguna entrada del catálogo con este título en settings/opds.lua: %1",
    -- meguru/ui/catalog.lua
    ["the OPDS catalog is not available."] = "El catálogo OPDS no está disponible.",
    ["could not read the book file.\n%1"] = "No se pudo leer el archivo del libro.\n%1",
    -- meguru/ui/menu.lua
    ["New streams go in a folder named after the OPDS server (e.g. \"kavita\"), then their series. Streams already saved are not moved."] = "Los flujos nuevos van a una carpeta con el nombre del servidor OPDS (por ejemplo, «kavita») y, dentro, a la de su serie. Los que ya están guardados no se mueven.",
    ["Every .cbz on this device opens in Meguru instead of KOReader's own reader, until you turn this off. A file you set individually with “Open with…” keeps its own choice."] = "Todos los .cbz de este dispositivo se abren en Meguru en lugar del lector propio de KOReader, hasta que lo desactives. Los archivos que configuraste uno a uno con «Abrir con…» conservan su elección.",
    ["Leaves a .cover.jpg in a series folder, once, for programs other than KOReader — a file browser, a backup, another reader. KOReader itself does not draw folder covers. Turning a server off stops new files and leaves the ones already written."] = "Deja una sola vez un .cover.jpg en la carpeta de cada serie, para programas distintos de KOReader: un explorador de archivos, una copia de seguridad u otro lector. KOReader no dibuja portadas de carpeta. Al desactivar un servidor no se crean más archivos y los ya creados se quedan.",
    ["A local .cbz is titled from the ComicInfo.xml inside it — its own title, author, series, language and summary — rather than from the file name. With this off, the file name is the only title."] = "Los .cbz locales toman los datos del ComicInfo.xml que llevan dentro (título, autor, serie, idioma y resumen) en lugar del nombre del archivo. Con esto desactivado, el único título es el nombre del archivo.",
    ["Sends the page you have reached to the server as you read, so that server's own app keeps your place. Only a page you have actually turned to is sent: re-reading an earlier page never moves the server backwards, and a book the server has finished is never marked unread."] = "Envía al servidor la página a la que has llegado mientras lees, para que su propia aplicación conserve tu sitio. Solo se envía una página a la que hayas pasado de verdad: releer una anterior nunca hace retroceder al servidor, y un libro que el servidor da por terminado nunca se marca como no leído.",
    ["Flashes the screen on each page turn, so a page cannot leave its ghost on the next one. This covers Meguru books only — other books, and the menus, keep KOReader's own full refresh rate."] = "La pantalla parpadea en cada cambio de página para que no quede rastro de la anterior. Solo afecta a los libros de Meguru: los demás libros y los menús conservan la frecuencia de refresco completo de KOReader.",
    ["What opens Meguru's panel view: a long-press or a two-finger tap. The tap needs a multitouch screen, replaces the long-press, and takes over KOReader's corner taps while a Meguru book is open. Applies to all Meguru books."] = "Qué abre la vista de viñetas de Meguru: una pulsación larga o un toque con dos dedos. El toque necesita pantalla multitáctil, sustituye a la pulsación larga y ocupa los toques en las esquinas de KOReader mientras haya un libro de Meguru abierto. Se aplica a todos los libros de Meguru.",
    ["Lets a swipe up or down along the left or right edge of the screen run the reader's own edge-swipe gesture while a panel view is open. By default that is brightness on the left and warmth on the right, but it follows whatever is set in Gestures. Off by default, because the edges sit close to the swipe down that closes a panel view and can be hit by accident."] = "Permite que, con una vista de viñetas abierta, deslizar hacia arriba o hacia abajo por el borde izquierdo o derecho ejecute el gesto de borde del lector. De fábrica es el brillo a la izquierda y la calidez a la derecha, pero sigue lo que esté configurado en Gestos. Viene desactivado porque los bordes quedan cerca del deslizamiento hacia abajo que cierra la vista y se pueden tocar sin querer.",
    ["Books opened in Meguru are left out of KOReader's reading statistics: no reading time, page turns or sessions are counted for them. Other books are unaffected. Takes effect the next time a book is opened."] = "Los libros abiertos en Meguru quedan fuera de las estadísticas de lectura de KOReader: no se cuentan tiempo, páginas ni sesiones. Los demás libros no cambian. Se aplica la próxima vez que se abra un libro.",
    ["The rows whose subject is a server rather than the book on screen: where a stream's files are saved on this device, and the cover files written beside the series folder for other programs."] = "Las opciones que tratan de un servidor y no del libro en pantalla: dónde se guardan en este dispositivo los archivos de un flujo y las portadas que se dejan en la carpeta de la serie para otros programas.",
    -- meguru/ui/open.lua
    ["could not open the book.\nMarker written to:\n%1"] = "No se pudo abrir el libro.\nEl marcador se guardó en:\n%1",
    ["%1 — %2, page %3 (Server)"] = "%1 — %2, página %3 (servidor)",
    ["%1 — %2 (Server)"] = "%1 — %2 (servidor)",
    ["%1 — %2, page %3"] = "%1 — %2, página %3",
    ["could not find a page stream for “%1”."] = "No se encontró un flujo de páginas para «%1».",
    ["could not write the book file.\n%1"] = "No se pudo escribir el archivo del libro.\n%1",
    -- meguru/ui/reader.lua
    ["Automatically rotates the whole view by 90° when the current page is wider than tall (e.g. a double-page spread stored as one big horizontal image), and back when a normal page is shown again."] = "Gira toda la vista 90° cuando la página actual es más ancha que alta (por ejemplo, una doble página guardada como una sola imagen horizontal) y la devuelve a su sitio al llegar a una página normal.",
    ["Page tone, applied by the renderer: above 1.0 darkens and hardens the page, below it lifts and flattens it. It applies to panels as well. Long-press this row to set what new Meguru books start at."] = "Tono de la página, aplicado al dibujarla: por encima de 1.0 la oscurece y endurece; por debajo la aclara y suaviza. También se aplica a las viñetas. Mantén pulsada esta fila para elegir con qué valor empiezan los libros nuevos de Meguru.",
    ["Dithers the page into sixteen grey levels as it is written to the screen, which is how a scanned page has been shown here so far. Off writes each pixel flat instead — smoother on a screen whose controller dithers an 8-bit framebuffer itself, banded on one that does not. Remembered for this series; long-press this row to set what new Meguru books start at."] = "Trama la página en dieciséis niveles de gris al escribirla en pantalla, que es como se han mostrado hasta ahora las páginas escaneadas. Desactivado, cada píxel se escribe tal cual: más suave en pantallas cuyo controlador ya trama la imagen de 8 bits y con bandas en las que no. Se recuerda para esta serie; mantén pulsada esta fila para elegir con qué valor empiezan los libros nuevos de Meguru.",
    ["Hands the page to the panel's controller to dither itself; on a colour Kobo it is also the flag that promotes the refresh to a colour waveform. On by default on a screen that offers this row, because these pages are dithered for every screen that cannot dither itself. Remembered for this series; long-press this row to set what new Meguru books start at."] = "Deja que el controlador de la pantalla trame la página; en una Kobo en color es también lo que activa el refresco en color. Viene activado en las pantallas que ofrecen esta fila, porque estas páginas ya se traman para las que no pueden hacerlo solas. Se recuerda para esta serie; mantén pulsada esta fila para elegir con qué valor empiezan los libros nuevos de Meguru.",
    ["Removes the rainbow shimmer that fine black-and-white artwork picks up on a colour e-ink screen, by filtering the page as it is painted. Needs the filter's native libraries, which ship with the plugin; without them this row is not offered. Costs a moment on each page's first paint. Remembered for this series; long-press this row to set what new Meguru books start at."] = "Quita los reflejos irisados que el dibujo fino en blanco y negro produce en una pantalla de tinta electrónica en color, filtrando la página al dibujarla. Necesita las bibliotecas nativas del filtro, que vienen con el plugin; sin ellas esta fila no aparece. Retrasa un momento la primera vez que se dibuja cada página. Se recuerda para esta serie; mantén pulsada esta fila para elegir con qué valor empiezan los libros nuevos de Meguru.",
    ["Colour intensity of the page: below 1.0 the colours are drained towards grey, above it they are pushed further apart, and 1.0 is the file's own colour. It applies to panels as well. Remembered for this series; long-press this row to set what new Meguru books start at."] = "Intensidad del color de la página: por debajo de 1.0 los colores tiran a gris, por encima se separan más, y 1.0 es el color propio del archivo. También se aplica a las viñetas. Se recuerda para esta serie; mantén pulsada esta fila para elegir con qué valor empiezan los libros nuevos de Meguru.",
    ["How a page is zoomed to the screen: full shows the whole cropped page, width fills the screen width, height fills the screen height."] = "Cómo se ajusta la página a la pantalla: «completa» muestra toda la página recortada, «anchura» llena el ancho de la pantalla y «altura» llena el alto.",
    ["Trims the empty margins around the artwork. \"auto\" also removes a printed page number from the bottom gutter when one is found, and leaves an almost-blank page — a chapter divider, a title page — entirely uncropped instead of zooming into a small element. Nothing is cropped if nothing is found."] = "Recorta los márgenes vacíos alrededor del dibujo. «automático» quita además el número de página impreso del margen inferior cuando lo encuentra, y deja sin recortar las páginas casi en blanco (un separador de capítulo, una portadilla) en lugar de ampliar un elemento pequeño. Si no encuentra nada, no recorta nada.",
    ["Which way the pages are read. \"left to right\" is a western book; \"manga (right to left)\" is a Japanese one, where the pages turn the other way and the earlier page of a spread is the right-hand one. Remembered for this series; new Meguru books start in manga order — long-press this row to change that default."] = "En qué sentido se leen las páginas. «occidental» es un libro de izquierda a derecha; «manga (dcha. a izda.)» es uno japonés, donde las páginas pasan al revés y la primera de una doble página es la de la derecha. Se recuerda para esta serie; los libros nuevos de Meguru empiezan en sentido manga: mantén pulsada esta fila para cambiarlo.",
    ["Shows two pages side by side, the way a printed book falls open. \"in landscape\" does it only while the screen is turned on its side, \"always\" in either orientation. A page the artist drew as one wide image is always shown whole and on its own, and the pairing starts again after it, so a printed spread never lands halfway through a pair. Remembered for this series; long-press this row to set what new Meguru books start at."] = "Muestra dos páginas juntas, como un libro impreso abierto. «en horizontal» lo hace solo con la pantalla girada y «siempre» en cualquier orientación. Una página dibujada como una sola imagen ancha se muestra siempre entera y sola, y los pares vuelven a empezar después de ella, así que una doble página impresa nunca queda a mitad de un par. Se recuerda para esta serie; mantén pulsada esta fila para elegir con qué valor empiezan los libros nuevos de Meguru.",
    ["Shifts the pairs of the run you are reading one page back: off pairs 1+2, 3+4; on leaves the run's first page standing alone and pairs 2+3, 4+5, so on page 7 you see 6+7 rather than 7+8. It applies from where you set it. A page the artist drew as one wide image ends it by itself — the pairs after a spread are as they fall unless you set it again there — which is also the row's way of telling you where you are. Turn it on for a book whose spreads read one page out: a cover or a title page that is its own page, or a printed spread the file counts as one."] = "Atrasa una página los pares del tramo que estás leyendo: con «no» los pares son 1+2 y 3+4; con «sí» la primera página del tramo queda sola y los pares son 2+3 y 4+5, así que en la página 7 ves 6+7 en lugar de 7+8. Se aplica desde donde lo actives. Una página dibujada como una sola imagen ancha lo termina: los pares posteriores vuelven a su orden salvo que lo actives otra vez allí, y así la fila te indica también dónde estás. Actívalo en libros cuyas dobles páginas salen descuadradas por una: una portada o portadilla que ocupa su propia página, o una doble página impresa que el archivo cuenta como una.",
    ["The crop trims each page's inner margin, which would butt the two pages of a spread together at the middle. With this on, the space left over once the artwork is fitted to the screen goes back into that gutter — never more than the margin the page itself has, and never enough to make the artwork smaller. With it off, a pair is drawn exactly as the crop left it. Remembered for this series; long-press this row to set what new Meguru books start at."] = "El recorte quita el margen interior de cada página, y eso pegaría las dos páginas de un par por el centro. Con esto activado, el espacio que sobra al ajustar el dibujo a la pantalla vuelve a ese margen central: nunca más del que tiene la propia página y nunca tanto que el dibujo se haga más pequeño. Desactivado, el par se dibuja tal como lo dejó el recorte. Se recuerda para esta serie; mantén pulsada esta fila para elegir con qué valor empiezan los libros nuevos de Meguru.",
    ["What the panel view shows. \"panel cut\" shows the panels the detector found, one at a time; \"pan & zoom\" keeps the page whole and moves a window over it; \"free view\" shows the page alone. \"off\" leaves the gesture to KOReader, and is remembered for the series like the views are. Long-press this row to make a view the default for new books. This is Meguru's own panel view — a panel plugin that answers the long-press itself is its own."] = "Qué muestra la vista de viñetas. «viñeta» enseña una a una las viñetas detectadas; «recorrido» mantiene la página entera y mueve una ventana sobre ella; «libre» muestra la página sola. «no» deja el gesto a KOReader y se recuerda para la serie igual que las vistas. Mantén pulsada esta fila para que una vista sea la predeterminada en los libros nuevos. Esta es la vista de viñetas propia de Meguru: si otro plugin de viñetas responde a la pulsación larga, usa la suya.",
    ["the long-press"] = "la pulsación larga",
    ["the two-finger tap"] = "el toque con dos dedos",
    ["%1 answers %2; its own settings choose the panel view. \"%3\" leaves the gesture to it, while any of Meguru's three views takes it back. \"off\" turns panel zoom off for this book, and keeps it off when the book is reopened."] = "%1 responde a %2 y su vista de viñetas se elige en sus propios ajustes. «%3» le deja el gesto; cualquiera de las tres vistas de Meguru lo recupera. «no» desactiva la ampliación de viñetas en este libro, también cuando lo vuelvas a abrir.",
    ["Meguru: toggle pair offset (two-page view)"] = "Meguru: cambiar el desfase de pares (doble página)",
    ["Meguru: toggle panel view"] = "Meguru: activar o desactivar la vista de viñetas",
    -- meguru/updater.lua
    ["Couldn't reach GitHub. Check the connection and try again."] = "No se pudo conectar con GitHub. Comprueba la conexión e inténtalo de nuevo.",
    ["Meguru has no published release yet."] = "Meguru todavía no tiene ninguna versión publicada.",
    ["GitHub is refusing requests from this device right now. Try again later."] = "GitHub está rechazando las peticiones de este dispositivo. Inténtalo más tarde.",
    ["The latest release has no downloadable file."] = "La última versión no tiene ningún archivo para descargar.",
    ["GitHub answered with something Meguru could not read."] = "GitHub respondió algo que Meguru no pudo leer.",
    ["Couldn't check for updates."] = "No se pudieron buscar actualizaciones.",
    ["This build of KOReader has no archive support."] = "Esta versión de KOReader no puede abrir archivos comprimidos.",
    ["The downloaded file is not a Meguru release."] = "El archivo descargado no es una versión de Meguru.",
    ["The downloaded file is not the release it was asked for."] = "El archivo descargado no es la versión que se pidió.",
    ["Meguru does not know where it is installed, so it cannot update itself."] = "Meguru no sabe dónde está instalado, así que no puede actualizarse.",
    ["Meguru is installed as a symlink to its source, so it cannot update itself. Update it there instead."] = "Meguru está instalado como enlace simbólico a su código, así que no puede actualizarse. Actualízalo allí.",
    ["Could not create %1."] = "No se pudo crear %1.",
    ["Could not download the update."] = "No se pudo descargar la actualización.",
    ["Could not unpack the update: %1"] = "No se pudo descomprimir la actualización: %1",
    ["Could not move the installed copy aside: %1"] = "No se pudo apartar la copia instalada: %1",
    ["The update failed and the previous copy of Meguru could not be put back. It is in %1."] = "La actualización falló y no se pudo restaurar la copia anterior de Meguru. Está en %1.",
    ["Could not install the update: %1"] = "No se pudo instalar la actualización: %1",
    ["Downloading Meguru %1…"] = "Descargando Meguru %1…",
    ["Meguru was updated to %1."] = "Meguru se actualizó a la versión %1.",
    ["Meguru %1 is available (you have %2).\n\nInstall it now?"] = "Meguru %1 está disponible (tienes la %2).\n\n¿Instalarlo ahora?",
    ["Install now"] = "Instalar ahora",
    ["Checking for updates…"] = "Buscando actualizaciones…",
    ["This build of Meguru does not declare a version, so there is nothing to compare."] = "Esta copia de Meguru no indica su versión, así que no hay nada que comparar.",
    ["Open the release page?"] = "¿Abrir la página de la versión?",
    ["Meguru is up to date (%1)."] = "Meguru está al día (%1).",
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
    -- Meguru solo enseña lo que trae el archivo: se completa con los metadatos personalizados
    local reader = require("apps/reader/readerui").instance
    if reader and reader.document then
        local custom = BookInfo.extendProps({}, reader.document.file)
        for field, key in pairs({ title = "title", series = "series", volume = "series_index", authors = "authors", description = "description" }) do
            fields[field] = custom[key] or fields[field]
        end
    end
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
