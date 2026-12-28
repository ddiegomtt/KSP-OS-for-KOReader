<p align="center">
  <img src="assets/logo_ksp_os.png" alt="KSP OS for KOReader" width="100%" />
</p>

<h1 align="center">KSP OS for KOReader</h1>

<p align="center">
  <strong>Sony PSP XMB native interface plugin for KOReader · Universal (Kindle · Kobo · PocketBook · Android / Boox · Desktop)</strong>
</p>

---

## Compatible Devices / Dispositivos compatibles

**KSP OS `v2.1.1`** automatically adapts storage roots, screen aspect ratios, frontlight/warmth ranges, USB transfer (`KindleMTP` / `USBMS`), hardware buttons, and color/E-Ink buffers (`BB8`, `RGB32`, `RGB24`) across:

- **Kindle** (Paperwhite, Oasis, Scribe, Basic, Colorsoft — includes optional Upstart boot splash & autostart)
- **Kobo** (Clara, Libra, Sage, Forma, Elipsa, Colour — full hardware page-turn button & USBMS support)
- **PocketBook** (Era, InkPad, Verse — `/mnt/ext1` & physical keys)
- **Android / Onyx Boox / Bigme / Meebook** (`/sdcard` & full-bleed aspect ratio scaling)
- **Linux / macOS Desktop & Emulator** (keyboard navigation + live contrast LUT)

---

## Features / Características

- **Authentic Sony PSP XMB Home:** 9 categories (*Ajustes*, *Leyendo*, *Biblioteca*, *Libros*, *Manga*, *Archivos*, *Colecciones*, *Notas*, *Red*), top-left 90° geometric `KSP OS` logo, live clock, charging battery indicator, Wi-Fi and frontlight icons while they are on, and real **`ICON0`** book/manga covers with adaptive shadows & borders.
- **Continue reading:** the book you left off is selected on power-on and after a long sleep, with progress and estimated time left.
- **PIC1-style backdrop & book sleep screen:** resting on a book shows its cover, blurred, behind the list; the sleep screen shows cover, chapter and progress over the wave. Both can be turned off in *Configuración de KSP OS*.
- **Search, sort, filter & series:** *Buscar y ordenar* in *Biblioteca*, *Libros* and *Manga* (title, author, last read, recently added; unread / reading / finished). Volumes are grouped by metadata or file name, and finishing one offers the next.
- **Authors:** *Autores* in *Biblioteca* and *Libros* lists every author with their books.
- **Memory Stick:** in *Ajustes*, see the free space and the size of each folder, and clean up the reading data and saved covers of deleted books.
- **Notas:** browse and export highlights to `KSP_OS_subrayados.md`, jump back to the page, and review KOReader's *Vocabulary Builder* words as flash cards.
- **9 Built-in 16-Gray E-Ink Silk Waves (Portrait & Landscape):** 3 wave families (**Horizonte**, **Niebla**, **Clásico**) × 3 tones (**Oscuro**, **Plata**, **Claro**) — zero pixelation/dithering on E-Ink, plus custom `.png`/`.jpg` wallpaper support in `<storage>/wallpapers` and an *Original* mode that changes the wave every month, like the PSP.
- **Live Global Theme Contrast Slider (`0%–100%`):** in **`△ Opciones › Brillo, calidez y contraste`**, control **Brightness**, **Warmth**, **Frontlight toggle**, and a real-time FFI LUT **Theme Contrast** slider affecting the entire UI.
- **Manga metadata:** △ › *Metadatos* on a manga searches MangaDex; you pick the right entry and which fields to use (series, author, genres, synopsis), for one volume or the whole series. By default it only fills in what is missing. The file itself is never modified, and the original data can be restored.
- **PSP Reader, Meguru & System Dialog Skin:** zero-ghosting `"flashui"` region refresh on bottom/top reader menus (EPUB, PDF, and Meguru's 5 curated tabs), plus Sony PSP styling for KOReader notifications, *"Opening book..."*, confirmations, and live USB/MTP transfer screens. All of Meguru's text (panel, menus, help, notices, updater) is shown in Spanish when KOReader is. Long-press an option in the bottom panel to make it the default.
- **Subdivided Settings:** dedicated **Configuración de KSP OS** separated cleanly from KOReader's native top-menu tabs.
- **Built-in GitHub OTA Updater:** check, download, and install updates right from your e-reader (**Ajustes › Configuración de KSP OS › Actualización del sistema**). What's new is shown once after each update.

---

## Installation / Instalación

1. Download **`KSP-OS-v2.1.1.zip`** from [Releases](https://github.com/ddiegomtt/KSP-OS-for-KOReader/releases).
2. Extract the **`kspos.koplugin`** folder into your KOReader `plugins/` directory:
   - **Kindle:** `/mnt/us/koreader/plugins/kspos.koplugin`
   - **Kobo:** `.adds/koreader/plugins/kspos.koplugin`
   - **PocketBook:** `applications/koreader/plugins/kspos.koplugin`
   - **Android / Boox:** `koreader/plugins/kspos.koplugin`
3. Restart KOReader and open **Tools › KSP OS › Abrir KSP OS**.
4. *(Optional)* Enable **Abrir KSP OS al iniciar KOReader** inside **Ajustes › Configuración de KSP OS**.
