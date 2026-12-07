#!/bin/sh
# ==============================================================================
# Instalador de arranque RÁPIDO en KOReader + Pantalla de Carga PSP (KSP OS)
# Arranca directo desde la pantalla de carga con splash estilo Sony PSP.
# Compatible con Kindle Paperwhite 6 / FW 5.x (ejecutar desde KOReader o SSH)
# ==============================================================================

set -u

KOREADER_DIR="/mnt/us/koreader"
KOREADER_SH="${KOREADER_DIR}/koreader.sh"
AUTOSTART_SH="${KOREADER_DIR}/autostart_koreader.sh"
ENABLE_FLAG="/mnt/us/ENABLE_KOREADER_BOOT"
UPSTART_CONF="/etc/upstart/koreader-autostart.conf"
KSP_BOOT_SRC="${KOREADER_DIR}/plugins/kspos.koplugin/assets/boot"

echo "====================================================="
echo "  Instalador Arranque Rápido KSP OS / KOReader (PSP)"
echo "====================================================="

# 1. Verificaciones previas
if [ "$(id -u)" -ne 0 ]; then
    echo "[ERROR] Este script debe ejecutarse como root."
    exit 1
fi

if [ ! -d "/etc/upstart" ]; then
    echo "[ERROR] No se encontró /etc/upstart (este Kindle no usa Upstart)."
    exit 1
fi

if [ ! -x "${KOREADER_SH}" ] && [ ! -f "${KOREADER_SH}" ]; then
    echo "[ERROR] No se encontró ${KOREADER_SH}."
    echo "        Verifica que KOReader esté instalado en /mnt/us/koreader/"
    exit 1
fi

# Copiar imágenes de carga estilo PSP a /mnt/us/koreader/ para acceso directo en boot
if [ -f "${KSP_BOOT_SRC}/boot_ksp_1.png" ]; then
    cp -f "${KSP_BOOT_SRC}/boot_ksp_1.png" "${KOREADER_DIR}/boot_ksp_1.png"
fi
if [ -f "${KSP_BOOT_SRC}/boot_ksp_2.png" ]; then
    cp -f "${KSP_BOOT_SRC}/boot_ksp_2.png" "${KOREADER_DIR}/boot_ksp_2.png"
fi

# 2. Crear el script lanzador temprano con pantalla de carga PSP (fbink)
echo "[1/4] Creando ${AUTOSTART_SH} (splash PSP + --framework_stop)..."
cat << 'EOF' > "${AUTOSTART_SH}"
#!/bin/sh
# Lanzador temprano de KOReader con pantalla de carga estilo Sony PSP (KSP OS)

trap "" HUP TERM

LOG="/mnt/us/koreader/autostart.log"
LOCK="/var/tmp/koreader_autostart_done"
ENABLE_FLAG="/mnt/us/ENABLE_KOREADER_BOOT"
DISABLE_FLAG="/mnt/us/DISABLE_KOREADER_BOOT"
KOREADER_DIR="/mnt/us/koreader"
KOREADER_SH="${KOREADER_DIR}/koreader.sh"
FBINK_SRC="${KOREADER_DIR}/fbink"
FBINK_TMP="/var/tmp/fbink_ksp"

# Garantiza que solo se dispare una vez por encendido (al salir de KOReader vuelve normal a Kindle)
if [ -f "${LOCK}" ]; then
    exit 0
fi
touch "${LOCK}"

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $1" >> "${LOG}" 2>/dev/null
}

show_splash() {
    IMG="$1"
    FLAGS="$2"
    if [ ! -f "${IMG}" ] || [ ! -f "${FBINK_SRC}" ]; then
        return
    fi
    if [ ! -x "${FBINK_TMP}" ]; then
        cp -pf "${FBINK_SRC}" "${FBINK_TMP}" 2>/dev/null
        chmod 755 "${FBINK_TMP}" 2>/dev/null
    fi
    if [ -x "${FBINK_TMP}" ]; then
        "${FBINK_TMP}" -q ${FLAGS} -g "file=${IMG},w=-1,halign=CENTER,valign=CENTER" >/dev/null 2>&1 || true
    fi
}

# Esperar hasta 20 s a que /mnt/us esté montado (normalmente ya está listo en 0-1 s)
i=0
while [ ! -f "${KOREADER_SH}" ] && [ "${i}" -lt 20 ]; do
    sleep 1
    i=$((i + 1))
done

if [ ! -f "${KOREADER_SH}" ]; then
    exit 0
fi

# Interruptor de emergencia accesible desde PC por USB
if [ -f "${DISABLE_FLAG}" ] || [ ! -f "${ENABLE_FLAG}" ]; then
    log "[SKIP] Arranque automático desactivado por bandera en /mnt/us."
    exit 0
fi

# Evitar conflicto si el Kindle arrancó conectado en modo almacenamiento USB
if command -v lipc-get-prop >/dev/null 2>&1; then
    USB_STATE="$(lipc-get-prop com.lab126.volumd driveModeState 2>/dev/null || echo 0)"
    if [ "${USB_STATE}" = "1" ]; then
        log "[SKIP] Kindle conectado por USB (driveModeState=1)."
        exit 0
    fi
fi

# Evitar instancias duplicadas
if pgrep -f "reader\.lua" >/dev/null 2>&1; then
    log "[SKIP] KOReader ya está en ejecución."
    exit 0
fi

# Buscar PNGs de carga PSP (en /mnt/us/koreader/ o dentro de kspos.koplugin/assets/boot/)
BOOT_1="${KOREADER_DIR}/boot_ksp_1.png"
BOOT_2="${KOREADER_DIR}/boot_ksp_2.png"
[ ! -f "${BOOT_1}" ] && BOOT_1="${KOREADER_DIR}/plugins/kspos.koplugin/assets/boot/boot_ksp_1.png"
[ ! -f "${BOOT_2}" ] && BOOT_2="${KOREADER_DIR}/plugins/kspos.koplugin/assets/boot/boot_ksp_2.png"

log "[BOOT-SPLASH] Mostrando pantalla de carga KSP OS (PSP)..."
show_splash "${BOOT_1}" "-c -f"
sleep 1
show_splash "${BOOT_2}" ""
sleep 1

rm -f "${FBINK_TMP}" 2>/dev/null || true

log "[FAST-BOOT] Lanzando KOReader (--framework_stop)..."
nohup /bin/sh "${KOREADER_SH}" --framework_stop >> "${LOG}" 2>&1 </dev/null &
exit 0
EOF

chmod 755 "${AUTOSTART_SH}"

# 3. Activar bandera de seguridad en /mnt/us/
echo "[2/4] Activando bandera de seguridad ${ENABLE_FLAG} ..."
touch "${ENABLE_FLAG}"
rm -f "/mnt/us/DISABLE_KOREADER_BOOT"

# 4. Instalar servicio Upstart temprano (se dispara al iniciar lab126_gui, en la pantalla de carga)
echo "[3/4] Montando raíz en escritura (mntroot rw)..."
cleanup_ro() {
    sync
    mntroot ro >/dev/null 2>&1 || true
}
trap cleanup_ro EXIT INT TERM

if ! mntroot rw; then
    echo "[ERROR] No se pudo montar / en modo escritura."
    exit 1
fi

echo "[4/4] Escribiendo ${UPSTART_CONF} ..."
cat << 'EOF' > "${UPSTART_CONF}"
# Arranque rápido de KOReader con pantalla de carga PSP (KSP OS)
start on started lab126_gui

script
    if [ -x /mnt/us/koreader/autostart_koreader.sh ]; then
        /mnt/us/koreader/autostart_koreader.sh &
    fi
end script
EOF

chmod 644 "${UPSTART_CONF}"
sync
mntroot ro
trap - EXIT INT TERM

echo ""
echo "[OK] ¡Arranque rápido + pantalla de carga PSP (KSP OS) instalado!"
echo " - Al reiniciar el Kindle mostrará el splash KSP OS estilo Sony PSP"
echo "   con barra de carga en 2 pasos y abrirá KOReader automáticamente."
echo " - Seguridad: borra /mnt/us/ENABLE_KOREADER_BOOT desde PC o usa el botón"
echo "   'Desinstalar arranque del Kindle en KOReader' dentro de KOReader."
echo ""
exit 0
