# KSP OS for KOReader (`exmb.koplugin`)

**Kindle Station Portable OS** — Interfaz nativa **Sony PSP XMB** diseñada específicamente para **KOReader** en **Kindle Paperwhite 6 (7", E-Ink Carta 1300, 300 PPI)**.

Repositorio oficial: `https://github.com/ddiegomtt/KSP-OS-for-KOReader`

## Características principales

- **Assets 100 % prerenderizados para E-Ink (Carta 1300):**
  - **84 iconos PNG (`160×160` RGBA, supersampling 4×)** con curvas Bézier suaves, brillo perlado vertical y sombras Gaussianas prerenderizadas.
  - **6 fondos de onda PSP calibrados a la paleta nativa exacta de 16 grises E-Ink** (Vertical `1272×1696` y Horizontal `1696×1272`, cero pixelado ni *dithering*) en 3 temas: **PSP Clásico Oscuro**, **PSP Plata Oficial** y **Papel E-Ink Claro**.
  - **12 overlays translúcidos y sombras prerenderizadas** (`assets/ui/*.png`): panel derecho oficial con sombra Gaussiana izquierda, franja superior translúcida, scrim inferior del lector, halo radial de foco y sombra suave de portadas.
  - Uso estricto de `file_do_cache = false` en `ImageWidget` para evitar desbordamientos de la caché LRU de KOReader.
- **Panel lateral derecho oficial PSP (`△ Opciones`):**
  - Accesible desde `△ Opciones` (esquina inferior derecha), reloj/batería superior derecho o manteniendo pulsado cualquier libro/manga.
  - Incluye Abrir, Ficha del libro con portada real, Brillo y Calidez PSP, Luz frontal, Wi-Fi, Modo Noche, cambio de tema, Rotación, Actualización del sistema, Refresco completo, Suspender y KOReader nativo.
- **Actualización del sistema OTA desde GitHub (estilo PSP *System Update*):**
  - Preconfigurado apuntando a `ddiegomtt/KSP-OS-for-KOReader`.
  - Desde **Ajustes › Actualización del sistema**, comprueba el último *Release* en GitHub, muestra la confirmación y barra de carga estilo PSP, descarga e instala el `.zip` directamente con `ffi/archiver` y ofrece reiniciar KOReader.
- **Panel Lector PSP y notificaciones HUD:**
  - Asigna un gesto en KOReader a **«Abrir panel lector e-XMB (PSP)»** para abrir el panel translúcido sobre cualquier EPUB, PDF o manga en Meguru.

## Instalación en Kindle

1. Descarga el último `.zip` desde [Releases](https://github.com/ddiegomtt/KSP-OS-for-KOReader/releases).
2. Copia la carpeta `exmb.koplugin` dentro de:
   `/mnt/us/koreader/plugins/exmb.koplugin`
3. Reinicia KOReader y abre **Herramientas › e-XMB (PSP) › Abrir interfaz e-XMB**.

## Cómo publicar futuras versiones (OTA)

```bash
# 1. Sube la versión en _meta.lua y exmb_updater.lua (ej. "1.0.1")
git add .
git commit -m "Release v1.0.1"
git tag v1.0.1
git push origin main --tags
```

GitHub Actions empaquetará automáticamente `KSP-OS-exmb.koplugin-v1.0.1.zip` y creará el Release. Tu Kindle lo detectará al instante en **Ajustes › Actualización del sistema › Buscar actualización (GitHub)**.
