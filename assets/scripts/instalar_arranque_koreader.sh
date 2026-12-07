#!/bin/sh
# ==============================================================================
# Instalador de arranque RÁPIDO en KOReader para Kindle (Upstart · Early Boot)
# Arranca directo desde la pantalla de carga sin esperar a la interfaz de Amazon.
# Compatible con Kindle Paperwhite 6 / FW 5.x (ejecutar desde KOReader o SSH)
# ==============================================================================

set -u

KOREADER_DIR="/mnt/us/koreader"
KOREADER_SH="${KOREADER_DIR}/koreader.sh"
AUTOSTART_SH="${KOREADER_DIR}/autostart_koreader.sh"
ENABLE_FLAG="/mnt/us/ENABLE_KOREADER_BOOT"
UPSTART_CONF="/etc/upstart/koreader-autostart.conf"

echo "================================================="
echo "  Instalador Arranque Rápido en KOReader (Kindle)"
echo "================================================="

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

# 2. Crear el script lanzador temprano en /mnt/us/koreader/autostart_koreader.sh
echo "[1/4] Creando ${AUTOSTART_SH} (modo rápido --framework_stop)..."
cat << 'EOF' > "${AUTOSTART_SH}"
#!/bin/sh
# Lanzador temprano de KOReader al encender el Kindle (1 sola vez por reinicio)

trap "" HUP TERM

LOG="/mnt/us/koreader/autostart.log"
LOCK="/var/tmp/koreader_autostart_done"
ENABLE_FLAG="/mnt/us/ENABLE_KOREADER_BOOT"
DISABLE_FLAG="/mnt/us/DISABLE_KOREADER_BOOT"
KOREADER_SH="/mnt/us/koreader/koreader.sh"

# Garantiza que solo se dispare una vez por encendido (al salir de KOReader vuelve normal a Kindle)
if [ -f "${LOCK}" ]; then
    exit 0
fi
touch "${LOCK}"

log() {
    echo "$(date '+%Y-%m-%d %H:%M:%S') $1" >> "${LOG}" 2>/dev/null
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

# Breve espera de 2 s para que lipc/powerd estén listos (sin esperar al Home de Amazon)
sleep 2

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

log "[FAST-BOOT] Lanzando KOReader (--framework_stop) antes del Home de Amazon..."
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
# Arranque rápido de KOReader al iniciar lab126_gui (sin esperar al Home de Amazon)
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
echo "[OK] ¡Arranque rápido en KOReader instalado!"
echo " - Al reiniciar el Kindle, saltará directo de la pantalla de carga a KOReader"
echo "   sin esperar al menú de Amazon (modo --framework_stop)."
echo " - Al salir de KOReader, el Kindle volverá normal a su interfaz sin bucles."
echo " - Seguridad: si quieres desactivarlo desde un PC, borra /mnt/us/ENABLE_KOREADER_BOOT"
echo "   o usa el botón 'Desinstalar arranque del Kindle en KOReader' dentro de KOReader."
echo ""
exit 0
