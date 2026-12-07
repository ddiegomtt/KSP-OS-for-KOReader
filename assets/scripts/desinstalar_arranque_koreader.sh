#!/bin/sh
# ==============================================================================
# Desinstalador de arranque automático de KOReader para Kindle (Upstart)
# ==============================================================================

set -u

AUTOSTART_SH="/mnt/us/koreader/autostart_koreader.sh"
ENABLE_FLAG="/mnt/us/ENABLE_KOREADER_BOOT"
DISABLE_FLAG="/mnt/us/DISABLE_KOREADER_BOOT"
UPSTART_CONF="/etc/upstart/koreader-autostart.conf"

echo "=============================================="
echo "  Desinstalador Arranque en KOReader (Kindle)"
echo "=============================================="

if [ "$(id -u)" -ne 0 ]; then
    echo "[ERROR] Este script debe ejecutarse como root."
    exit 1
fi

rm -f "${ENABLE_FLAG}" "${DISABLE_FLAG}" "${AUTOSTART_SH}" "/mnt/us/koreader/boot_ksp.png" "/mnt/us/koreader/boot_ksp_1.png" "/mnt/us/koreader/boot_ksp_2.png"

if [ -f "${UPSTART_CONF}" ]; then
    cleanup_ro() {
        sync
        mntroot ro >/dev/null 2>&1 || true
    }
    trap cleanup_ro EXIT INT TERM

    if ! mntroot rw; then
        echo "[ERROR] No se pudo montar / en modo escritura."
        exit 1
    fi

    rm -f "${UPSTART_CONF}"
    sync
    mntroot ro
    trap - EXIT INT TERM
    echo "[OK] Eliminado ${UPSTART_CONF}."
else
    echo "[INFO] ${UPSTART_CONF} no existía."
fi

echo "[OK] Arranque automático en KOReader desinstalado por completo."
exit 0
