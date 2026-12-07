<p align="center">
  <img src="assets/logo_ksp_os.png" alt="KSP OS for KOReader" width="760" />
</p>

# KSP OS for KOReader

Una interfaz estilo **Sony PSP · XMB** para [KOReader](https://github.com/koreader/koreader), pensada y calibrada para pantallas E-Ink en escala de grises.

Hecha para el **Kindle Paperwhite de 12.ª generación / Paperwhite 6** (7", 1272 × 1696, 300 PPI, Carta 1300).

> **Estado:** en desarrollo activo y pruebas en hardware real. Mantén siempre una copia de respaldo de tu carpeta `koreader` antes de instalar o actualizar.

## ¿Para qué sirve?

KOReader es un lector muy completo, pero su interfaz es técnica y llena de listas. **KSP OS** es un plugin (`kspos.koplugin`) que reemplaza la pantalla principal y añade controles rápidos inspirados en la **Cross Media Bar (XMB)** de PlayStation Portable, sin quitar nada de lo que KOReader ya hace: tus libros, mangas, ajustes y plugins siguen funcionando igual.

## Qué incluye

- **Inicio XMB clásico (cruz horizontal y vertical):** categorías dedicadas con iconos propios para *Ajustes*, *Leyendo*, *Biblioteca* (libros y mangas juntos), *Libros*, *Manga* (icono 「バン！」 estilo PSP), *Colecciones* y *Red*, logo **KSP OS** arriba a la derecha con reloj y batería PSP `[|||]`, y barra inferior directa con **`○ Salir`**, **`□ Fondo`** y **`△ Opciones`**.
- **Carátulas reales estilo menú de juegos de PSP (`ICON0`):** cada libro o manga muestra su portada real flotando sobre sombra Gaussiana prerenderizada y marco blanco en el título activo, con caché ligera en disco para desplazamiento instantáneo en E-Ink.
- **Selector de fondo de pantalla (`□ Fondo`):** cambia entre las 3 ondas calibradas a 16 grises E-Ink (*PSP Clásico Oscuro*, *PSP Plata Oficial*, *Papel E-Ink Claro*) o elige cualquier imagen `.png`/`.jpg` propia desde `/mnt/us/wallpapers` (o `/mnt/us/Pictures`).
- **Gráficos 100 % prerenderizados para E-Ink:** ondas vectoriales calibradas a la paleta nativa de 16 grises (sin degradados que pixeleen), 84 iconos PNG con curvas Bézier suaves y sombras/transparencias prerenderizadas para máximo contraste y bajo uso de RAM (`file_do_cache = false`).
- **3 temas visuales integrados:** *PSP Clásico Oscuro*, *PSP Plata Oficial* y *Papel E-Ink Claro* (en vertical y horizontal PSP).
- **Panel lateral derecho oficial (`△ Opciones`):** accesible desde la esquina inferior derecha, tocando el reloj/batería o manteniendo pulsado cualquier libro/manga. Permite abrir, ver ficha con portada real, ajustar brillo y calidez, alternar Wi-Fi, modo noche, tema, rotación, refresco completo o suspender el Kindle.
- **Pantallas propias del sistema:** Ficha del libro con portada real sobre sombra suave, Brillo y Calidez táctil con checkbox PSP, confirmaciones y pantalla de conexión USB (KindleMTP).
- **Panel Lector PSP y notificaciones HUD:** barra superior y scrim translúcido inferior sobre cualquier EPUB, PDF o manga (asignable a un gesto en KOReader), más notificaciones breves en barra superior estilo PSP.
- **Integración con plugins y menús de KOReader:** acceso directo desde el XMB a todos los ajustes nativos de KOReader, además de [Meguru](https://github.com/Craftwork2720/meguru.koplugin), [Rakuyomi](https://github.com/hanatsumi/rakuyomi), OPDS, Calibre y KindleMTP.
- **Actualización del sistema desde el Kindle (OTA GitHub):** pantalla de búsqueda, confirmación y barra de carga estilo *System Update* de PSP que descarga e instala el paquete directamente desde GitHub.

## Instalar

1. Descarga `KSP-OS-vX.Y.Z.zip` desde [Releases](https://github.com/ddiegomtt/KSP-OS-for-KOReader/releases).
2. Copia la carpeta `kspos.koplugin` dentro de `koreader/plugins/` en tu Kindle *(si tenías la versión anterior `exmb.koplugin`, bórrala para no duplicar el plugin)*.
3. Reinicia KOReader y entra en **Herramientas › KSP OS › Abrir KSP OS** *(puedes activar «Abrir KSP OS al iniciar KOReader» desde el mismo menú o desde Ajustes del XMB)*.

## Actualizar desde el Kindle

Ve a **Ajustes › Actualización del sistema › Buscar actualización (GitHub)**.

Comprueba si existe una versión más reciente en este repositorio, muestra las notas de la versión, pide confirmación antes de descargar e instalar y ofrece reiniciar KOReader al finalizar.

## Publicar una versión (para quien mantiene el repo)

El Kindle consulta el último **Release** de `ddiegomtt/KSP-OS-for-KOReader`.

1. Actualiza el número de versión en `_meta.lua` y `EXMBUpdater.VERSION` en `exmb_updater.lua`.
2. Crea el commit y sube el tag `v` + el número de versión (por ejemplo `v1.0.1`):
   ```bash
   git add .
   git commit -m "Release v1.0.1"
   git tag v1.0.1
   git push origin main --tags
   ```
3. GitHub Actions (`.github/workflows/release.yml`) empaqueta automáticamente `KSP-OS-vX.Y.Z.zip` con la carpeta `kspos.koplugin/` dentro y publica el Release.

## Créditos e inspiración

- El diseño se inspira en la interfaz **XMB (Cross Media Bar)** de **PlayStation Portable (PSP)** de Sony. Este proyecto es independiente: no está afiliado ni respaldado por Sony Interactive Entertainment y todos sus iconos, ondas y recursos fueron redibujados desde cero para E-Ink.
- Funciona sobre [KOReader](https://github.com/koreader/koreader) (AGPL-3.0).
- **Meguru** (de Craftwork2720), **Rakuyomi** y **KindleMTP** pertenecen a sus respectivos autores; **KSP OS** solo se integra con ellos cuando están instalados y no incluye su código.
