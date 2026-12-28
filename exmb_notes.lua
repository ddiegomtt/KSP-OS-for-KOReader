-- Categoría "Notas": subrayados de los libros y repaso del vocabulario de KOReader
local DataStorage = require("datastorage")
local Device = require("device")
local DocSettings = require("docsettings")
local ReadHistory = require("readhistory")
local RenderText = require("ui/rendertext")
local Screen = Device.screen
local UIManager = require("ui/uimanager")
local util = require("util")

local EXMBTheme = require("exmb_theme")
local Dialogs = require("exmb_dialogs")
local Library = require("exmb_library")

local Notes = {}

------------------------------------------------------------------------
-- Subrayados
------------------------------------------------------------------------
local function readHighlights(filepath)
    local list = {}
    local ok, ds = pcall(DocSettings.open, DocSettings, filepath)
    if not ok or not ds then return list end
    for _, a in ipairs(ds:readSetting("annotations") or {}) do
        if a.drawer and a.text and a.text ~= "" then table.insert(list, a) end
    end
    return list
end

local function getAnnotatedBooks()
    local books = {}
    for _, entry in ipairs(ReadHistory.hist or {}) do
        if entry.file and util.fileExists(entry.file) and DocSettings:hasSidecarFile(entry.file) then
            local highlights = readHighlights(entry.file)
            if #highlights > 0 then
                local book = Library.newItem(entry.file)
                book.highlights = highlights
                table.insert(books, book)
            end
        end
    end
    return books
end

local function describe(a)
    local parts = {}
    if a.chapter and a.chapter ~= "" then table.insert(parts, a.chapter) end
    local page = a.pageref or a.pageno
    if page then table.insert(parts, "pág. " .. tostring(page)) end
    if a.datetime then
        local y, m, d = a.datetime:match("^(%d+)-(%d+)-(%d+)")
        if y then table.insert(parts, d .. "/" .. m .. "/" .. y) end
    end
    return table.concat(parts, "  ·  ")
end

local function oneLine(text)
    return (text:gsub("%s+", " "):gsub("^ ", ""))
end

function Notes.exportHighlights(books)
    local path = EXMBTheme.getStorageRoot() .. "/KSP_OS_subrayados.md"
    local out = { "# Subrayados · KSP OS", "" }
    for _, book in ipairs(books) do
        table.insert(out, "## " .. book.title .. "\n")
        for _, a in ipairs(book.highlights) do
            table.insert(out, "> " .. oneLine(a.text) .. "\n")
            if a.note and a.note ~= "" then table.insert(out, "**Nota:** " .. oneLine(a.note) .. "\n") end
            table.insert(out, "_" .. describe(a) .. "_\n")
        end
    end
    -- Primero a un temporal: un disco lleno no debe dejar a medias la exportación anterior
    local fh, err = io.open(path .. ".tmp", "w")
    if not fh then return nil, err end
    local ok, werr = fh:write(table.concat(out, "\n"))
    local closed, cerr = fh:close()
    if ok and closed then
        ok, werr = os.rename(path .. ".tmp", path)
        if ok then return path end
    end
    os.remove(path .. ".tmp")
    return nil, werr or cerr
end

------------------------------------------------------------------------
-- Vocabulario: base de datos e intervalos de repaso del plugin Vocabulary Builder
------------------------------------------------------------------------
local vocab_db
local function getVocabDB()
    if not util.fileExists(DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3") then return nil end
    if vocab_db == nil then
        local ok, db = pcall(dofile, "plugins/vocabbuilder.koplugin/db.lua")
        vocab_db = ok and type(db) == "table" and db or false
    end
    return vocab_db or nil
end

-- due: solo las palabras cuyo repaso ya toca
-- shortcut: 320 palabras como mucho, paginar si alguien tiene un vocabulario mayor
local function getWords(due)
    local db = getVocabDB()
    local words = {}
    if not db then return words end
    for start = 1, 320, 32 do
        local items = {}
        for i = start, start + 31 do items[i] = {} end
        if not pcall(db._select_items, db, items, start, due and os.time() or nil) then break end
        for i = start, start + 31 do
            if not items[i].word then return words end
            table.insert(words, items[i])
        end
    end
    return words
end

------------------------------------------------------------------------
-- Tarjeta a pantalla completa, común a subrayados y vocabulario
------------------------------------------------------------------------
local PSPCardView = Dialogs.PSPDialog:extend{
    header = "",
    count = 1,
    index = 1,
    getCard = nil, -- function(index) -> { title, text, sub, actions = { { label, cb } } }
}

function PSPCardView:init()
    self:initDialog()
    self.hits = {}
    self.line_offset = 0
end

function PSPCardView:go(index)
    if index < 1 or index > self.count then return end
    self.index = index
    self.line_offset = 0
    UIManager:setDirty(self, "ui")
end

function PSPCardView:paintTo(bb, x, y)
    local w, h = self.dimen.w, self.dimen.h
    local s = function(px) return Screen:scaleBySize(px) end
    local c = self.theme:getColors()
    local f = self.theme:getFonts(w, h)
    local card = self.getCard(self.index)
    self.hits = {}

    self.theme:paintWave(bb, x, y, w, h)
    local top_h = self.theme:paintTopStrip(bb, x, y, w, string.format("%s  %d / %d", self.header, self.index, self.count), nil)

    local pad = s(34)
    local tw = w - pad * 2
    local ty = y + top_h + s(46)
    self.theme:paintText(bb, x + pad, ty, f.title, card.title, c.fg, tw, c.shadow)
    bb:paintRect(x + pad, ty + s(12), tw, math.max(2, s(2)), c.line)
    if card.sub and card.sub ~= "" then
        self.theme:paintText(bb, x + pad, ty + s(38), f.sub, card.sub, c.sub, tw, c.shadow)
    end

    local text_y = ty + s(84)
    local line_h = s(32)
    local legend_y = y + h - s(30)
    self.page_lines = math.max(1, math.floor((legend_y - s(64) - text_y) / line_h))
    local lines = Dialogs.wrapLines(card.text or "", f.item, tw)
    self.more_lines = #lines > self.line_offset + self.page_lines
    for i = 1, self.page_lines do
        local ln = lines[self.line_offset + i]
        if not ln then break end
        self.theme:paintText(bb, x + pad, text_y + (i - 1) * line_h, f.item, ln, c.fg, tw, c.shadow)
    end
    if self.more_lines then
        self.theme:paintScrollDownTriangle(bb, x + math.floor(w / 2), legend_y - s(48))
    end

    local col_w = math.floor(w / #card.actions)
    for i, act in ipairs(card.actions) do
        local bx = x + (i - 1) * col_w
        local lw = math.min(col_w, RenderText:sizeUtf8Text(0, false, f.cat, act.label, true).x)
        self.theme:paintText(bb, bx + math.floor((col_w - lw) / 2), legend_y, f.cat, act.label, c.fg, col_w, c.shadow)
        table.insert(self.hits, { x1 = bx, x2 = bx + col_w, y1 = legend_y - s(40), y2 = y + h, cb = act.cb })
    end
    self.theme:applyContrast(bb)
end

function PSPCardView:onTap(arg, ges)
    local tx, ty = ges.pos.x, ges.pos.y
    for _, b in ipairs(self.hits) do
        if tx >= b.x1 and tx < b.x2 and ty >= b.y1 and ty <= b.y2 then
            b.cb()
            return true
        end
    end
    return true
end

function PSPCardView:onSwipe(arg, ges)
    local dir = ges.direction
    if dir == "north" and self.more_lines then
        self.line_offset = self.line_offset + self.page_lines
        UIManager:setDirty(self, "ui")
    elseif dir == "south" and self.line_offset > 0 then
        self.line_offset = math.max(0, self.line_offset - self.page_lines)
        UIManager:setDirty(self, "ui")
    elseif dir == "west" and not self.locked then
        self:go(self.index + 1)
    elseif dir == "east" then
        if self.index == 1 or self.locked then return self:onClose() end
        self:go(self.index - 1)
    end
    return true
end

function PSPCardView:onCloseWidget()
    if self.onClosed then self.onClosed() end
    Dialogs.PSPDialog.onCloseWidget(self)
end

Notes.PSPCardView = PSPCardView

-- view: XMBView que abre la tarjeta
local function showHighlight(view, book, index)
    local card
    card = PSPCardView:new{
        plugin_path = view.plugin_path,
        theme_id = view.theme.theme,
        header = "Subrayado",
        count = #book.highlights,
        index = index,
        getCard = function(i)
            local a = book.highlights[i]
            local text = a.text
            if a.note and a.note ~= "" then text = text .. " — Nota: " .. a.note end
            return {
                title = book.title,
                sub = describe(a),
                text = text,
                actions = {
                    { label = "✕ Ir al libro", cb = function()
                        UIManager:close(card)
                        view.onOpenBook(book.filepath, function(ui)
                            ui.bookmark:gotoBookmark(a.page, a.pos0)
                        end)
                    end },
                    { label = "○ Volver", cb = function() card:onClose() end },
                },
            }
        end,
    }
    UIManager:show(card)
end

local function lookup(view, word)
    if view.ui and view.ui.dictionary then
        view.ui.dictionary:onLookupWord(word, true)
    end
end

local function showReview(view, words)
    local db = getVocabDB()
    local card
    local revealed = false
    local function answer(got)
        local item = words[card.index]
        db:gotOrForgot(item, got)
        pcall(db.batchUpdateItems, db, { item })
        revealed = false
        if card.index == card.count then
            card:onClose()
        else
            card:go(card.index + 1)
        end
    end
    card = PSPCardView:new{
        plugin_path = view.plugin_path,
        theme_id = view.theme.theme,
        header = "Repaso",
        count = #words,
        locked = true, -- se avanza respondiendo
        getCard = function(i)
            local item = words[i]
            if not revealed then
                return {
                    title = item.word,
                    sub = "¿Recuerdas qué significa?",
                    actions = {
                        { label = "✕ Mostrar", cb = function()
                            revealed = true
                            UIManager:setDirty(card, "ui")
                        end },
                        { label = "○ Volver", cb = function() card:onClose() end },
                    },
                }
            end
            local context = (item.prev_context or "") .. " «" .. item.word .. "» " .. (item.next_context or "")
            return {
                title = item.word,
                sub = item.book_title,
                text = context,
                actions = {
                    { label = "✕ La sé", cb = function() answer(true) end },
                    { label = "□ No la sé", cb = function() answer(false) end },
                    { label = "△ Diccionario", cb = function() lookup(view, item.word) end },
                },
            }
        end,
        onClosed = function()
            view:refreshCurrentDrill()
            UIManager:setDirty(view, "ui")
        end,
    }
    UIManager:show(card)
end

------------------------------------------------------------------------
-- Listado de la categoría
------------------------------------------------------------------------
local function backItem(view, sub)
    return { title = "Volver", sub = sub, icon = "sub_back", action = function() view:popDrill() end }
end

function Notes.buildItems(view)
    local items = {}
    local words = getWords()
    if #words > 0 then
        local due = getWords(true)
        table.insert(items, {
            title = "Repasar vocabulario",
            sub = #due > 0 and string.format("%d %s", #due, #due == 1 and "palabra pendiente" or "palabras pendientes") or "Nada pendiente por ahora",
            icon = "cat_notes",
            action = function()
                if #due > 0 then showReview(view, due) end
            end,
        })
        table.insert(items, {
            title = "Vocabulario",
            sub = string.format("%d %s ›", #words, #words == 1 and "palabra" or "palabras"),
            icon = "ic_font",
            action = function()
                local list = { backItem(view, "Volver a Notas") }
                for _, item in ipairs(words) do
                    table.insert(list, {
                        title = item.word,
                        sub = item.book_title,
                        icon = "ic_search",
                        action = function() lookup(view, item.word) end,
                    })
                end
                view:pushDrill("Vocabulario", list)
            end,
        })
    end

    local books = getAnnotatedBooks()
    for _, book in ipairs(books) do
        table.insert(items, {
            title = book.title,
            sub = string.format("%d %s ›", #book.highlights, #book.highlights == 1 and "subrayado" or "subrayados"),
            icon = "sub_book",
            cover = book.filepath,
            action = function()
                local list = { backItem(view, "Volver a Notas") }
                for i, a in ipairs(book.highlights) do
                    table.insert(list, {
                        title = oneLine(a.text),
                        sub = describe(a),
                        icon = "cat_notes",
                        action = function() showHighlight(view, book, i) end,
                    })
                end
                view:pushDrill(book.title, list)
            end,
        })
    end
    if #books > 0 then
        table.insert(items, {
            title = "Exportar subrayados",
            sub = "Guarda todos en KSP_OS_subrayados.md",
            icon = "ic_more",
            action = function()
                local path, err = Notes.exportHighlights(books)
                UIManager:show(require("ui/widget/infomessage"):new{
                    text = path and ("Subrayados guardados en:\n" .. path) or ("No se pudo exportar:\n" .. tostring(err)),
                    timeout = 5,
                })
            end,
        })
    end
    if #items == 0 then
        table.insert(items, {
            title = "Sin notas todavía",
            sub = "Subraya texto o busca palabras mientras lees",
            icon = "cat_notes",
        })
    end
    return items
end

return Notes
