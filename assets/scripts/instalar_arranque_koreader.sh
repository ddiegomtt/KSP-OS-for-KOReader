#!/bin/sh
# ==============================================================================
# Instalador de arranque automático de KOReader para Kindle (Upstart)
# Compatible con Kindle Paperwhite 6 / FW 5.x (ejecutar desde Terminal KOReader o SSH)
# ==============================================================================

set -u

KOREADER_DIR="/mnt/us/koreader"
KOREADER_SH="${KOREADER_DIR}/koreader.sh"
AUTOSTART_SH="${KOREADER_DIR}/autostart_koreader.sh"
ENABLE_FLAG="/mnt/us/ENABLE_KOREADER_BOOT"
UPSTART_CONF="/etc/upstart/koreader-autostart.conf"

echo "=========================================="
echo "  Instalador Arranque en KOReader (Kindle)"
echo "=========================================="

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

# 2. Crear el script ejecutor en /mnt/us/koreader/autostart_koreader.sh
echo "[1/4] Creando ${AUTOSTART_SH} ..."
cat << 'EOF' > "${AUTOSTART_SH}"
#!/bin/sh
# Lanzador automático de KOReader al encender el Kindle (con salvaguardas anti-bootloop)

LOG="/mnt/us/koreader/autostart.log"
ENABLE_FLAG="/mnt/us/ENABLE_KOREADER_BOOT"
DISABLE_FLAG="/mnt/us/DISABLE_KOREADER_BOOT"
KOREADER_SH="/mnt/us/koreader/koreader.sh"

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $1" >> "${LOG}" 2>/dev/null
}

# Esperar hasta 30 s a que /mnt/us esté montado y disponible
i=0
while [ ! -f "${KOREADER_SH}" ] && [ "${i}" -lt 30 ]; do
    sleep 1
    i=$((i + 1))
done

if [ ! -f "${KOREADER_SH}" ]; then
    exit 0
fi

# Interruptores de seguridad en /mnt/us/ (accesibles desde PC por USB)
if [ -f "${DISABLE_FLAG}" ] || [ ! -f "${ENABLE_FLAG}" ]; then
    log "[SKIP] Arranque automático desactivado por bandera en /mnt/us."
    exit 0
fi

log "[BOOT] Esperando 12s a que el sistema del Kindle termine de estabilizarse..."
sleep 12

# Re-verificar bandera tras la espera
if [ -f "${DISABLE_FLAG}" ] || [ ! -f "${ENABLE_FLAG}" ]; then
    log "[SKIP] Cancelado tras espera."
    exit 0
fi

# Evitar conflicto si el Kindle está en modo almacenamiento USB
if command -v lipc-get-prop >/dev/null 2>&1; then
    USB_STATE="$(lipc-get-prop com.lab126.volumd driveModeState 2>/dev/null || echo 0)"
    if [ "${USB_STATE}" = "1" ]; then
        log "[SKIP] Kindle conectado por USB (driveModeState=1)."
        exit 0
    fi
fi

# Evitar lanzar una segunda instancia si KOReader ya está corriendo
if pgrep -f "reader\.lua" >/dev/null 2>&1; then
    log "[SKIP] KOReader ya está en ejecución."
    exit 0
fi

log "[START] Lanzando ${KOREADER_SH}..."
/bin/sh "${KOREADER_SH}" >> "${LOG}" 2>&1 &
exit 0
EOF

chmod 755 "${AUTOSTART_SH}"

# 3. Activar bandera de seguridad en /mnt/us/
echo "[2/4] Activando bandera de seguridad ${ENABLE_FLAG} ..."
touch "${ENABLE_FLAG}"
rm -f "/mnt/us/DISABLE_KOREADER_BOOT"

# 4. Instalar servicio Upstart en /etc/upstart/ (remonte rw seguro -> siempre vuelve a ro)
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
# Arranque automático seguro de KOReader tras framework_ready
start on framework_ready
stop on stopping framework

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
echo "[OK] ¡Instalación completada con éxito!"
echo " - Al reiniciar el Kindle, abrirá KOReader automáticamente (~12s después de iniciar)."
echo " - Seguridad: si alguna vez quieres desactivarlo desde un PC, borra:"
echo "     /mnt/us/ENABLE_KOREADER_BOOT"
echo " - Registro de arranque: /mnt/us/koreader/autostart.log"
echo ""
exit 0
