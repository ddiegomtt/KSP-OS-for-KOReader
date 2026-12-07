#!/bin/sh
# ==============================================================================
# Instalador de arranque automático en KOReader + Pantalla de Carga PSP (KSP OS)
# Espera a framework_ready (sin barra de Kindle encima) y lanza KOReader --asap
# de inmediato (0s de espera) mostrando el splash PSP mientras carga KOReader.
# ==============================================================================

set -u

KOREADER_DIR="/mnt/us/koreader"
KOREADER_SH="${KOREADER_DIR}/koreader.sh"
AUTOSTART_SH="${KOREADER_DIR}/autostart_koreader.sh"
ENABLE_FLAG="/mnt/us/ENABLE_KOREADER_BOOT"
UPSTART_CONF="/etc/upstart/koreader-autostart.conf"
KSP_BOOT_SRC="${KOREADER_DIR}/plugins/kspos.koplugin/assets/boot"

echo "====================================================="
echo "  Instalador Arranque KSP OS / KOReader (Sin barra)"
echo "====================================================="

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
    exit 1
fi

# Copiar imágenes de carga estilo PSP a /mnt/us/koreader/
if [ -f "${KSP_BOOT_SRC}/boot_ksp_1.png" ]; then
    cp -f "${KSP_BOOT_SRC}/boot_ksp_1.png" "${KOREADER_DIR}/boot_ksp_1.png"
elif [ -f "${KSP_BOOT_SRC}/boot_horizon_dark_1.png" ]; then
    cp -f "${KSP_BOOT_SRC}/boot_horizon_dark_1.png" "${KOREADER_DIR}/boot_ksp_1.png"
fi

if [ -f "${KSP_BOOT_SRC}/boot_ksp_2.png" ]; then
    cp -f "${KSP_BOOT_SRC}/boot_ksp_2.png" "${KOREADER_DIR}/boot_ksp_2.png"
elif [ -f "${KSP_BOOT_SRC}/boot_horizon_dark_2.png" ]; then
    cp -f "${KSP_BOOT_SRC}/boot_horizon_dark_2.png" "${KOREADER_DIR}/boot_ksp_2.png"
fi

echo "[1/4] Creando ${AUTOSTART_SH} (disparo exacto en framework_ready + --asap)..."
cat << 'EOF' > "${AUTOSTART_SH}"
#!/bin/sh
# Lanzador limpio de KOReader al completarse framework_ready (cero barra de Kindle encima)

trap "" HUP TERM

LOG="/mnt/us/koreader/autostart.log"
LOCK="/var/tmp/koreader_autostart_done"
ENABLE_FLAG="/mnt/us/ENABLE_KOREADER_BOOT"
DISABLE_FLAG="/mnt/us/DISABLE_KOREADER_BOOT"
KOREADER_DIR="/mnt/us/koreader"
KOREADER_SH="${KOREADER_DIR}/koreader.sh"
FBINK_SRC="${KOREADER_DIR}/fbink"
FBINK_TMP="/var/tmp/fbink_ksp"

# 1 sola vez por reinicio (al salir de KOReader vuelve limpio al Kindle normal)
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
    if [ ! -f "${IMG}" ]; then
        return
    fi
    if [ -f "${FBINK_SRC}" ]; then
        if [ ! -x "${FBINK_TMP}" ]; then
            cp -pf "${FBINK_SRC}" "${FBINK_TMP}" 2>>"${LOG}"
            chmod 755 "${FBINK_TMP}" 2>>"${LOG}"
        fi
        if [ -x "${FBINK_TMP}" ]; then
            "${FBINK_TMP}" -q ${FLAGS} -g "file=${IMG},w=-1,halign=CENTER,valign=CENTER" >>"${LOG}" 2>&1 && return
        fi
    fi
}

# Esperar si /mnt/us aún estuviera montándose
i=0
while [ ! -f "${KOREADER_SH}" ] && [ "${i}" -lt 20 ]; do
    sleep 1
    i=$((i + 1))
done
[ ! -f "${KOREADER_SH}" ] && exit 0

# Interruptor de seguridad en /mnt/us/
if [ -f "${DISABLE_FLAG}" ] || [ ! -f "${ENABLE_FLAG}" ]; then
    log "[SKIP] Desactivado por bandera en /mnt/us."
    exit 0
fi

# Evitar conflicto con modo USB
if command -v lipc-get-prop >/dev/null 2>&1; then
    USB_STATE="$(lipc-get-prop com.lab126.volumd driveModeState 2>/dev/null || echo 0)"
    if [ "${USB_STATE}" = "1" ]; then
        log "[SKIP] Kindle en modo USB."
        exit 0
    fi
fi

# Evitar instancia duplicada
if pgrep -f "reader\.lua" >/dev/null 2>&1; then
    log "[SKIP] KOReader ya está ejecutándose."
    exit 0
fi

# Al dispararse en framework_ready, la barra de carga de Kindle ya terminó al 100%.
# Mostramos inmediatamente la pantalla de carga PSP mientras lanza KOReader (--asap).
BOOT_1="${KOREADER_DIR}/boot_ksp_1.png"
BOOT_2="${KOREADER_DIR}/boot_ksp_2.png"
[ ! -f "${BOOT_1}" ] && BOOT_1="${KOREADER_DIR}/plugins/kspos.koplugin/assets/boot/boot_ksp_1.png"
[ ! -f "${BOOT_2}" ] && BOOT_2="${KOREADER_DIR}/plugins/kspos.koplugin/assets/boot/boot_ksp_2.png"

log "[BOOT] framework_ready alcanzado. Mostrando splash PSP y lanzando KOReader --asap..."
show_splash "${BOOT_1}" "-c -f"
nohup /bin/sh "${KOREADER_SH}" --asap >> "${LOG}" 2>&1 </dev/null &
sleep 1
show_splash "${BOOT_2}" ""
rm -f "${FBINK_TMP}" 2>/dev/null || true
exit 0
EOF

chmod 755 "${AUTOSTART_SH}"

echo "[2/4] Activando bandera de seguridad ${ENABLE_FLAG} ..."
touch "${ENABLE_FLAG}"
rm -f "/mnt/us/DISABLE_KOREADER_BOOT"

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

echo "[4/4] Escribiendo ${UPSTART_CONF} (start on framework_ready)..."
cat << 'EOF' > "${UPSTART_CONF}"
# Arranque automático de KOReader justo al terminar la barra de carga de Kindle
start on framework_ready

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
echo "[OK] ¡Arranque limpio en KOReader actualizado!"
echo " - Espera a que termine la barra de Kindle (sin solaparse sobre KSP OS)."
echo " - Muestra la pantalla de carga PSP y abre KOReader de inmediato (--asap)."
echo " - El botón 'Salir al Kindle normal' devuelve siempre a la interfaz de Kindle."
echo ""
exit 0
