local Archiver = require("ffi/archiver")
local DataStorage = require("datastorage")
local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local RenderText = require("ui/rendertext")
local Screen = Device.screen
local UIManager = require("ui/uimanager")
local https = require("ssl.https")
local http = require("socket.http")
local json = require("json")
local lfs = require("libs/libkoreader-lfs")
local ltn12 = require("ltn12")
local socketutil = require("socketutil")
local util = require("util")

local ok_nm, NetworkMgr = pcall(require, "ui/network/manager")
if not ok_nm then NetworkMgr = nil end

local EXMBTheme = require("exmb_theme")
local Dialogs = require("exmb_dialogs")

local EXMBUpdater = {}
EXMBUpdater.VERSION = "2.1.1"
-- Se enseña una vez al estrenar versión: actualizar junto con VERSION
EXMBUpdater.NEWS = {
    "Memory Stick: en Ajustes, espacio libre, lo que ocupa cada carpeta y limpieza de los datos de libros borrados.",
    "Fondo del libro: la portada se ve desenfocada y sin la onda, para que el menú se lea bien.",
    "Autores: nueva entrada en Biblioteca y Libros, con los libros de cada autor.",
    "Metadatos de manga: con △ sobre un manga, búscalo en MangaDex y elige tú la ficha y los datos. El archivo no cambia y se puede deshacer.",
    "Meguru en español al completo: panel, menús, ayudas, avisos y actualizador.",
    "Información de Meguru: el icono «i» abre una ficha con estilo PSP.",
    "Valor por defecto: en el panel inferior del lector, mantén pulsada una opción para usarla en los libros nuevos.",
    "Novedades: vuelve a ver esta lista en Ajustes › Configuración de KSP OS › Actualización del sistema.",
}
EXMBUpdater.NEWS_KEY = "kspos_news_seen"
EXMBUpdater.REPO_KEY = "kspos_github_repo"
EXMBUpdater.DEFAULT_REPO = "ddiegomtt/KSP-OS-for-KOReader"

------------------------------------------------------------------------
-- Helpers de versión, ruta segura y descarga HTTPS con redirecciones
------------------------------------------------------------------------
local function parseSemver(v)
    if type(v) ~= "string" then return 0, 0, 0 end
    local clean = v:gsub("^[vV]", "")
    local a, b, c = clean:match("(%d+)%.?(%d*)%.?(%d*)")
    return tonumber(a) or 0, tonumber(b) or 0, tonumber(c) or 0
end

function EXMBUpdater.isNewerVersion(remote_tag, local_ver)
    if not remote_tag or remote_tag == "" then return false end
    local r1, r2, r3 = parseSemver(remote_tag)
    local l1, l2, l3 = parseSemver(local_ver or EXMBUpdater.VERSION)
    if r1 ~= l1 then return r1 > l1 end
    if r2 ~= l2 then return r2 > l2 end
    if r3 ~= l3 then return r3 > l3 end
    return false
end

function EXMBUpdater.getRepo()
    local saved = G_reader_settings and G_reader_settings:readSetting(EXMBUpdater.REPO_KEY)
    local repo = (type(saved) == "string" and saved:match("%S")) and saved or EXMBUpdater.DEFAULT_REPO
    -- Acepta tanto "usuario/repo" como "https://github.com/usuario/repo"
    repo = repo:gsub("^%s+", ""):gsub("%s+$", "")
    repo = repo:gsub("^https?://github%.com/", ""):gsub("%.git$", ""):gsub("/+$", "")
    if repo == "" or not repo:find("/") then
        return EXMBUpdater.DEFAULT_REPO
    end
    return repo
end

function EXMBUpdater.setRepo(repo)
    local clean = tostring(repo or ""):gsub("^%s+", ""):gsub("%s+$", "")
    clean = clean:gsub("^https?://github%.com/", ""):gsub("%.git$", ""):gsub("/+$", "")
    if G_reader_settings then
        G_reader_settings:saveSetting(EXMBUpdater.REPO_KEY, clean)
    end
    return clean
end

-- Petición HTTP/HTTPS con manejo manual de redirecciones (necesario para GitHub Releases/zipball)
local function httpRequestWithRedirects(url, sink_factory, extra_headers, max_hops)
    max_hops = max_hops or 6
    local cur_url = url
    for _ = 1, max_hops do
        local is_https = cur_url:sub(1, 8) == "https://"
        local client = is_https and https or http
        local req_headers = {
            ["User-Agent"] = "e-XMB-KOReader-Updater/" .. EXMBUpdater.VERSION,
            ["Accept"] = "application/vnd.github+json",
        }
        if extra_headers then
            for k, v in pairs(extra_headers) do req_headers[k] = v end
        end

        local sink, finish_fn = sink_factory()
        socketutil:set_timeout(socketutil.LARGE_BLOCK_TIMEOUT, 60)
        local ok_req, code, resp_headers = client.request({
            url = cur_url,
            method = "GET",
            headers = req_headers,
            sink = sink,
            redirect = false,
        })
        socketutil:reset_timeout()

        local num_code = tonumber(code)
        if num_code and (num_code == 301 or num_code == 302 or num_code == 303 or num_code == 307 or num_code == 308) then
            if finish_fn then pcall(finish_fn, true) end
            local loc = resp_headers and (resp_headers.location or resp_headers.Location)
            if not loc or loc == "" then
                return nil, "Redirección sin destino (HTTP " .. tostring(code) .. ")"
            end
            cur_url = loc
        elseif ok_req and num_code and num_code >= 200 and num_code < 300 then
            local result = finish_fn and finish_fn(false) or true
            return result, nil, resp_headers
        else
            if finish_fn then pcall(finish_fn, true) end
            return nil, "Error HTTP " .. tostring(code or "red")
        end
    end
    return nil, "Demasiadas redirecciones"
end

-- Cuerpo de la respuesta, o nil y el error
function EXMBUpdater.fetchText(url, headers)
    return httpRequestWithRedirects(url, function()
        local chunks = {}
        return socketutil.table_sink(chunks), function()
            return table.concat(chunks)
        end
    end, headers)
end

local function fetchGitHubRelease(repo)
    local api_url = "https://api.github.com/repos/" .. repo .. "/releases/latest"
    local body_str, err = EXMBUpdater.fetchText(api_url)

    if body_str then
        local ok_j, data = pcall(json.decode, body_str)
        if ok_j and type(data) == "table" and data.tag_name then
            -- Preferir un asset .zip subido en el Release (ej. exmb.koplugin.zip); si no existe, usar zipball_url
            local dl_url = data.zipball_url
            local dl_size = 0
            if type(data.assets) == "table" then
                for _, a in ipairs(data.assets) do
                    if type(a) == "table" and type(a.name) == "string" and a.name:lower():match("%.zip$") and a.browser_download_url then
                        dl_url = a.browser_download_url
                        dl_size = tonumber(a.size) or 0
                        break
                    end
                end
            end
            return {
                version = tostring(data.tag_name):gsub("^[vV]", ""),
                tag = tostring(data.tag_name),
                name = tostring(data.name or data.tag_name),
                notes = tostring(data.body or ""),
                download_url = dl_url,
                expected_size = dl_size,
            }, nil
        end
    end

    -- Fallback: si el repo aún no tiene Releases publicados, consultar tags
    local tags_url = "https://api.github.com/repos/" .. repo .. "/tags?per_page=1"
    local tags_str, terr = EXMBUpdater.fetchText(tags_url)
    if tags_str then
        local ok_t, tdata = pcall(json.decode, tags_str)
        if ok_t and type(tdata) == "table" and type(tdata[1]) == "table" and tdata[1].name then
            local tag = tostring(tdata[1].name)
            return {
                version = tag:gsub("^[vV]", ""),
                tag = tag,
                name = "Etiqueta " .. tag,
                notes = "Actualización desde etiqueta de GitHub (" .. tag .. ").",
                download_url = tdata[1].zipball_url or ("https://github.com/" .. repo .. "/archive/refs/tags/" .. tag .. ".zip"),
                expected_size = 0,
            }, nil
        end
    end

    return nil, err or terr or "No se encontraron versiones en el repositorio."
end

function EXMBUpdater.showNews(plugin_path)
    G_reader_settings:saveSetting(EXMBUpdater.NEWS_KEY, EXMBUpdater.VERSION)
    local view
    view = Dialogs.PSPInfoView:new{
        plugin_path = plugin_path,
        theme_id = EXMBTheme.getSavedTheme(),
        header = "Novedades",
        title = "KSP OS v" .. EXMBUpdater.VERSION,
        paragraphs = EXMBUpdater.NEWS,
        actions = { { label = "✕ Continuar", cb = function() UIManager:close(view) end } },
    }
    UIManager:show(view, "flashui")
end

local function wrapLines(text, face, max_w, max_lines)
    if not text or text == "" then return {} end
    local clean = text:gsub("\r", ""):gsub("[#%*`]", ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if clean == "" then return {} end
    local lines, cur = {}, ""
    for word in clean:gmatch("%S+") do
        local cand = (cur == "") and word or (cur .. " " .. word)
        local w = RenderText:sizeUtf8Text(0, max_w * 2, face, cand, true).x
        if w <= max_w or cur == "" then
            cur = cand
        else
            table.insert(lines, cur)
            cur = word
            if max_lines and #lines >= max_lines then
                lines[#lines] = lines[#lines] .. "…"
                return lines
            end
        end
    end
    if cur ~= "" and (not max_lines or #lines < max_lines) then
        table.insert(lines, cur)
    end
    return lines
end

------------------------------------------------------------------------
-- Pantalla Oficial Sony PSP "Actualización del sistema" (Ref captura 12)
-- Estados: checking -> available / uptodate / error -> downloading -> installing -> done
------------------------------------------------------------------------
local PSPUpdateWizardView = InputContainer:extend{
    plugin_path = nil,
    theme_id = nil,
    repo = nil,
    covers_fullscreen = true,
}

function PSPUpdateWizardView:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.theme = EXMBTheme:new(self.plugin_path, self.theme_id)
    self.state = "checking"
    self.progress = 0.12
    self.status_title = "Buscando actualizaciones…"
    self.status_sub = "Conectando con GitHub (" .. tostring(self.repo or "") .. ")"
    self.release = nil
    self.hits = {}
    self.closed = false

    self.ges_events = {
        Tap   = { GestureRange:new{ ges = "tap",   range = self.dimen } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
    end
end

function PSPUpdateWizardView:onClose()
    if self.state ~= "downloading" and self.state ~= "installing" then
        UIManager:close(self)
    end
    return true
end

function PSPUpdateWizardView:onShow()
    UIManager:setDirty(self, "full")
    UIManager:scheduleIn(0.15, function()
        if not self.closed then
            self:runCheck()
        end
    end)
    return true
end

function PSPUpdateWizardView:onCloseWidget()
    self.closed = true
    if self.theme then self.theme:free() end
end

function PSPUpdateWizardView:repaintNow()
    if self.closed then return end
    UIManager:setDirty(self, "ui")
    pcall(UIManager.forceRePaint, UIManager)
end

function PSPUpdateWizardView:runCheck()
    local repo = self.repo or EXMBUpdater.getRepo()
    if not repo or repo == "" or not repo:find("/") then
        self.state = "error"
        self.status_title = "Repositorio GitHub no configurado"
        self.status_sub = "Configura tu repositorio (usuario/repo) en Ajustes › Actualización del sistema."
        self:repaintNow()
        return
    end

    self.state = "checking"
    self.progress = 0.25
    self.status_title = "Comprobando versión más reciente…"
    self.status_sub = "github.com/" .. repo
    self:repaintNow()

    local rel, err = fetchGitHubRelease(repo)
    if self.closed then return end

    if not rel then
        self.state = "error"
        self.status_title = "No se pudo comprobar la actualización"
        self.status_sub = tostring(err or "Verifica tu conexión Wi-Fi y el nombre del repositorio.")
        self:repaintNow()
        return
    end

    self.release = rel
    if EXMBUpdater.isNewerVersion(rel.version, EXMBUpdater.VERSION) then
        self.state = "available"
        self.status_title = "Nueva actualización disponible"
        self.status_sub = string.format("Versión actual: v%s   ›   Nueva versión: v%s", EXMBUpdater.VERSION, rel.version)
    else
        self.state = "uptodate"
        self.status_title = "El sistema ya está actualizado"
        self.status_sub = string.format("Versión instalada: v%s (última en GitHub: v%s)", EXMBUpdater.VERSION, rel.version)
    end
    self:repaintNow()
end

function PSPUpdateWizardView:runDownloadAndInstall()
    if not self.release or not self.release.download_url then return end

    local tmp_dir = DataStorage:getDataDir() .. "/cache"
    util.makePath(tmp_dir)
    local zip_path = tmp_dir .. "/exmb_update.zip"
    os.remove(zip_path)

    -- Fase 1: Descarga con progreso real en pantalla PSP
    self.state = "downloading"
    self.progress = 0.05
    self.status_title = "Descargando actualización v" .. tostring(self.release.version) .. "…"
    self.status_sub = "No apagues ni suspendas tu dispositivo durante la actualización."
    self:repaintNow()

    local expected = tonumber(self.release.expected_size) or 0
    local downloaded = 0
    local last_paint_bytes = 0

    local ok_dl, dl_err = httpRequestWithRedirects(
        self.release.download_url,
        function()
            local fh = io.open(zip_path, "wb")
            downloaded = 0
            last_paint_bytes = 0
            local sink = function(chunk, src_err)
                if not fh then return nil, "No se pudo crear archivo temporal" end
                if chunk then
                    fh:write(chunk)
                    downloaded = downloaded + #chunk
                    if downloaded - last_paint_bytes >= 65536 then
                        last_paint_bytes = downloaded
                        if expected > 0 then
                            self.progress = math.min(0.72, 0.05 + 0.67 * (downloaded / expected))
                        else
                            self.progress = math.min(0.70, self.progress + 0.05)
                        end
                        self.status_sub = string.format("Descargados %.0f KB… No apagues el dispositivo.", downloaded / 1024)
                        self:repaintNow()
                    end
                    return 1
                else
                    fh:close()
                    fh = nil
                    if src_err then return nil, src_err end
                    return 1
                end
            end
            local finish = function(aborted)
                if fh then fh:close(); fh = nil end
                if aborted then os.remove(zip_path) end
                return true
            end
            return sink, finish
        end,
        { ["Accept"] = "application/octet-stream, */*" }
    )

    if not ok_dl or not util.fileExists(zip_path) then
        os.remove(zip_path)
        self.state = "error"
        self.status_title = "Error al descargar la actualización"
        self.status_sub = tostring(dl_err or "La descarga se interrumpió.")
        self:repaintNow()
        return
    end

    -- Fase 2: Instalación con libarchive FFI (extracción segura dentro de kspos.koplugin)
    self.state = "installing"
    self.progress = 0.76
    self.status_title = "Instalando actualización v" .. tostring(self.release.version) .. "…"
    self.status_sub = "Extrayendo archivos en kspos.koplugin…"
    self:repaintNow()

    local arc = Archiver.Reader:new()
    if not arc:open(zip_path) then
        os.remove(zip_path)
        self.state = "error"
        self.status_title = "Paquete de actualización inválido"
        self.status_sub = "No se pudo abrir el archivo .zip descargado."
        self:repaintNow()
        return
    end

    -- Recolectar entradas válidas y detectar prefijo (raíz del repo, kspos.koplugin/ o exmb.koplugin/)
    local entries = {}
    local plugin_subdir_pattern = nil
    for entry in arc:iterate() do
        if entry.mode == "file" and type(entry.path) == "string" then
            local norm = entry.path:gsub("\\", "/")
            if norm:find("kspos%.koplugin/") then
                plugin_subdir_pattern = "kspos%.koplugin/(.+)$"
            elseif not plugin_subdir_pattern and norm:find("exmb%.koplugin/") then
                plugin_subdir_pattern = "exmb%.koplugin/(.+)$"
            end
            table.insert(entries, { index = entry.index, path = norm })
        end
    end

    local extracted = 0
    local total_files = math.max(1, #entries)
    local last_pct = 76

    for i, item in ipairs(entries) do
        local rel_path = nil
        if plugin_subdir_pattern then
            rel_path = item.path:match(plugin_subdir_pattern)
        else
            -- Quitar el primer directorio contenedor que añade GitHub zipball (repo-tag/...)
            local stripped = item.path:match("^[^/]+/(.+)$") or item.path
            if stripped:match("%.lua$") or stripped:match("^assets/") or stripped == "README.md" then
                rel_path = stripped
            end
        end

        if rel_path and rel_path ~= "" and not rel_path:find("%.%.") and not rel_path:match("^/") then
            local dest = self.plugin_path .. "/" .. rel_path
            local parent = dest:match("^(.+)/[^/]+$")
            if parent then util.makePath(parent) end
            if arc:extractToPath(item.index, dest) then
                extracted = extracted + 1
            end
        end

        local cur_pct = math.floor(76 + 24 * (i / total_files))
        if cur_pct - last_pct >= 6 or i == total_files then
            last_pct = cur_pct
            self.progress = cur_pct / 100
            self.status_sub = string.format("Instalando archivos (%d / %d)…", i, total_files)
            self:repaintNow()
        end
    end

    arc:close()
    os.remove(zip_path)

    if extracted == 0 then
        self.state = "error"
        self.status_title = "No se encontraron archivos del plugin"
        self.status_sub = "El .zip del repositorio debe contener main.lua o la carpeta kspos.koplugin/."
        self:repaintNow()
        return
    end

    self.state = "done"
    self.progress = 1.0
    self.status_title = "Actualización completada (v" .. tostring(self.release.version) .. ")"
    self.status_sub = string.format("Se instalaron %d archivos correctamente. Reinicia KOReader para aplicar.", extracted)
    self:repaintNow()
end

function PSPUpdateWizardView:paintTo(bb, x, y)
    local w, h = self.dimen.w, self.dimen.h
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self.theme:getColors()
    local f = self.theme:getFonts(w, h)
    self.hits = {}

    -- Fondo onda PSP + Franja superior translúcida oficial (Ref captura 12!)
    self.theme:paintWave(bb, x, y, w, h)
    self.theme:paintTopStrip(bb, x, y, w, "Actualización del sistema", "v" .. EXMBUpdater.VERSION)

    -- Icono superior centrado (Red / Engranaje prerenderizado)
    local cx = x + math.floor(w / 2)
    local ic_y = y + math.floor(h * 0.24)
    local ic_name = (self.state == "installing" or self.state == "done") and "sub_setting" or "cat_network"
    self.theme:paintIcon(bb, cx, ic_y, s(78), ic_name, true)

    -- Título centrado
    local ty = y + math.floor(h * 0.37)
    local tw = RenderText:sizeUtf8Text(0, w - s(64), f.title, self.status_title, true).x
    self.theme:paintText(bb, x + math.floor((w - tw) / 2), ty, f.title, self.status_title, c.fg, w - s(64), c.shadow)

    -- Subtítulo / detalle
    local sub_lines = wrapLines(self.status_sub, f.sub, w - s(88), 3)
    local sy = ty + s(38)
    for i, ln in ipairs(sub_lines) do
        local lw = RenderText:sizeUtf8Text(0, w - s(64), f.sub, ln, true).x
        self.theme:paintText(bb, x + math.floor((w - lw) / 2), sy + (i - 1) * s(24), f.sub, ln, c.sub, w - s(64), c.shadow)
    end

    -- Contenido específico por fase
    if self.state == "checking" or self.state == "downloading" or self.state == "installing" then
        local bar_w = math.floor(w * 0.68)
        local bar_x = x + math.floor((w - bar_w) / 2)
        local bar_y = y + math.floor(h * 0.54)
        self.theme:paintThinProgress(bb, bar_x, bar_y, bar_w, math.max(6, s(7)), self.progress)

        local pct_str = string.format("%d%%", math.floor(self.progress * 100 + 0.5))
        local pw = RenderText:sizeUtf8Text(0, w, f.cat, pct_str, true).x
        self.theme:paintText(bb, x + math.floor((w - pw) / 2), bar_y + s(34), f.cat, pct_str, c.fg, nil, c.shadow)
        self.theme:paintBottomLegend(bb, x, y, w, h, "Por favor, espera…")

    elseif self.state == "available" then
        -- Extracto de notas del Release si existen
        local opt_y = y + math.floor(h * 0.56)
        if self.release and self.release.notes and self.release.notes ~= "" then
            local nlines = wrapLines(self.release.notes, f.small, w - s(100), 3)
            local ny = y + math.floor(h * 0.48)
            for i, ln in ipairs(nlines) do
                local lw = RenderText:sizeUtf8Text(0, w - s(80), f.small, ln, true).x
                self.theme:paintText(bb, x + math.floor((w - lw) / 2), ny + (i - 1) * s(21), f.small, ln, c.dim, w - s(80), c.shadow)
            end
            opt_y = ny + #nlines * s(22) + s(34)
        end

        -- Opciones centradas sin cajas con subrayado blanco PSP (Ref captura 12 exacto!)
        local o1 = "Descargar e instalar actualización"
        local w1 = RenderText:sizeUtf8Text(0, w, f.item, o1, true).x
        local x1 = x + math.floor((w - w1) / 2)
        self.theme:paintText(bb, x1, opt_y, f.item, o1, c.fg, w - s(64), c.shadow)
        bb:paintRect(x1, opt_y + s(9), w1, math.max(2, s(2)), c.line)
        table.insert(self.hits, {
            x1 = x + s(32), y1 = opt_y - s(28), x2 = x + w - s(32), y2 = opt_y + s(24),
            cb = function() self:runDownloadAndInstall() end,
        })

        local o2 = "Cancelar"
        local o2y = opt_y + s(58)
        local w2 = RenderText:sizeUtf8Text(0, w, f.item, o2, true).x
        self.theme:paintText(bb, x + math.floor((w - w2) / 2), o2y, f.item, o2, c.dim, w - s(64), c.shadow)
        table.insert(self.hits, {
            x1 = x + s(32), y1 = o2y - s(28), x2 = x + w - s(32), y2 = o2y + s(24),
            cb = function() UIManager:close(self) end,
        })

        self.theme:paintBottomLegend(bb, x, y, w, h, "✕ Iniciar actualización     ○ Cancelar")

    elseif self.state == "done" then
        local opt_y = y + math.floor(h * 0.56)
        local o1 = "Reiniciar KOReader ahora"
        local w1 = RenderText:sizeUtf8Text(0, w, f.item, o1, true).x
        local x1 = x + math.floor((w - w1) / 2)
        self.theme:paintText(bb, x1, opt_y, f.item, o1, c.fg, w - s(64), c.shadow)
        bb:paintRect(x1, opt_y + s(9), w1, math.max(2, s(2)), c.line)
        table.insert(self.hits, {
            x1 = x + s(32), y1 = opt_y - s(28), x2 = x + w - s(32), y2 = opt_y + s(24),
            cb = function()
                UIManager:close(self)
                if UIManager.restartKOReader then
                    UIManager:restartKOReader()
                end
            end,
        })

        local o2 = "Más tarde"
        local o2y = opt_y + s(58)
        local w2 = RenderText:sizeUtf8Text(0, w, f.item, o2, true).x
        self.theme:paintText(bb, x + math.floor((w - w2) / 2), o2y, f.item, o2, c.dim, w - s(64), c.shadow)
        table.insert(self.hits, {
            x1 = x + s(32), y1 = o2y - s(28), x2 = x + w - s(32), y2 = o2y + s(24),
            cb = function() UIManager:close(self) end,
        })

        self.theme:paintBottomLegend(bb, x, y, w, h, "✕ Reiniciar     ○ Más tarde")

    else
        -- uptodate o error
        local opt_y = y + math.floor(h * 0.58)
        local o1 = "Aceptar"
        local w1 = RenderText:sizeUtf8Text(0, w, f.item, o1, true).x
        local x1 = x + math.floor((w - w1) / 2)
        self.theme:paintText(bb, x1, opt_y, f.item, o1, c.fg, w - s(64), c.shadow)
        bb:paintRect(x1, opt_y + s(9), w1, math.max(2, s(2)), c.line)
        table.insert(self.hits, {
            x1 = x, y1 = opt_y - s(32), x2 = x + w, y2 = y + h,
            cb = function() UIManager:close(self) end,
        })
        self.theme:paintBottomLegend(bb, x, y, w, h, "✕ Aceptar")
    end
    self.theme:applyContrast(bb)
end

function PSPUpdateWizardView:onTap(arg, ges)
    local tx, ty = ges.pos.x, ges.pos.y
    for _, h in ipairs(self.hits) do
        if tx >= h.x1 and tx <= h.x2 and ty >= h.y1 and ty <= h.y2 then
            if h.cb then h.cb() end
            return true
        end
    end
    return true
end

function PSPUpdateWizardView:onSwipe(arg, ges)
    if ges.direction == "east" then return self:onClose() end
    return false
end

------------------------------------------------------------------------
-- Puntos de entrada públicos: Configurar Repo + Lanzar Asistente PSP
------------------------------------------------------------------------
function EXMBUpdater.promptConfigureRepo(on_saved)
    local dlg
    dlg = InputDialog:new{
        title = "Repositorio GitHub (KSP OS)",
        description = "Introduce usuario/repositorio o la URL completa de GitHub:",
        input = EXMBUpdater.getRepo(),
        input_hint = "ddiegomtt/KSP-OS-for-KOReader",
        buttons = {
            {
                {
                    text = "Cancelar",
                    id = "close",
                    callback = function()
                        UIManager:close(dlg)
                    end,
                },
                {
                    text = "Guardar",
                    is_enter_default = true,
                    callback = function()
                        local saved = EXMBUpdater.setRepo(dlg:getInputText())
                        UIManager:close(dlg)
                        if on_saved then on_saved(saved) end
                    end,
                },
            },
        },
    }
    UIManager:show(dlg)
    dlg:onShowKeyboard()
end

function EXMBUpdater.startUpdateCheck(plugin_path, theme_id)
    local repo = EXMBUpdater.getRepo()
    local launch = function()
        UIManager:show(PSPUpdateWizardView:new{
            plugin_path = plugin_path,
            theme_id = theme_id,
            repo = EXMBUpdater.getRepo(),
        })
    end

    if repo == "" then
        EXMBUpdater.promptConfigureRepo(function(saved)
            if saved and saved ~= "" then
                if NetworkMgr and NetworkMgr.runWhenOnline then
                    NetworkMgr:runWhenOnline(launch)
                else
                    launch()
                end
            end
        end)
        return
    end

    if NetworkMgr and NetworkMgr.runWhenOnline then
        NetworkMgr:runWhenOnline(launch)
    else
        launch()
    end
end

EXMBUpdater.PSPUpdateWizardView = PSPUpdateWizardView

return EXMBUpdater
