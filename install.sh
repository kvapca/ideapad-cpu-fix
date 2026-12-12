#!/bin/sh
# Install or update (or with --uninstall, remove) the IdeaPad 400 MHz fix.
set -e
cd "$(dirname "$0")"
[ "$(id -u)" = 0 ] || { echo "Run as root: sudo sh $0${1:+ $1}"; exit 1; }

if [ "$1" = "--uninstall" ]; then
    systemctl disable --now cpu-profile-sync.service 2>/dev/null || true
    rm -f /usr/local/sbin/cpu-profile-sync \
          /etc/systemd/system/cpu-profile-sync.service \
          /etc/udev/rules.d/99-cpu-profile-sync.rules
    systemctl daemon-reload
    udevadm control --reload
    echo "Removed."
    exit 0
fi

model="$(cat /sys/class/dmi/id/product_name 2>/dev/null) $(cat /sys/class/dmi/id/product_version 2>/dev/null)"
case "$model" in
    *82FE*|*14ITL05*) ;;
    *) echo "Warning: written for IdeaPad 5 14ITL05 (82FE), this is: $model" ;;
esac
[ -e /sys/firmware/acpi/platform_profile ] || { echo "No /sys/firmware/acpi/platform_profile - nothing to do here."; exit 1; }

install -m 0755 cpu-profile-sync          /usr/local/sbin/
install -m 0644 cpu-profile-sync.service  /etc/systemd/system/
install -m 0644 99-cpu-profile-sync.rules /etc/udev/rules.d/
systemctl daemon-reload
udevadm control --reload
systemctl enable --now cpu-profile-sync.service
echo "Installed. Current profile: $(cat /sys/firmware/acpi/platform_profile)"
