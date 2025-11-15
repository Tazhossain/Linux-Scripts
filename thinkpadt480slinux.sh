#!/usr/bin/env bash
if [ "$(id -u)" -ne 0 ]; then exec sudo bash "$0" "$@"; fi
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
export APT_LISTCHANGES_FRONTEND=none

echo "ThinkPad T480s Linux Setup - Taz"

detect_pkg_manager() {
    if command -v apt-get >/dev/null 2>&1; then
        echo "apt-get"
    elif command -v dnf >/dev/null 2>&1; then
        echo "dnf"
    elif command -v pacman >/dev/null 2>&1; then
        echo "pacman"
    elif command -v zypper >/dev/null 2>&1; then
        echo "zypper"
    else
        echo "unsupported"
    fi
}

PKG_MGR=$(detect_pkg_manager)

if [ "$PKG_MGR" = "unsupported" ]; then
    echo "Unsupported package manager" >&2
    exit 1
fi

safe_install() {
    case $PKG_MGR in
        apt-get)
            apt-get update -y -qq 2>/dev/null || true
            apt-get install -y -qq --no-install-recommends --allow-unauthenticated "$@" 2>/dev/null || true
            ;;
        dnf)
            dnf install -y -q "$@" 2>/dev/null || true
            ;;
        pacman)
            pacman -Sy --noconfirm --needed "$@" 2>/dev/null || true
            ;;
        zypper)
            zypper install -y --no-confirm "$@" 2>/dev/null || true
            ;;
    esac
}

safe_install software-properties-common ca-certificates curl gnupg lsb-release apt-transport-https dirmngr

safe_install fwupd intel-microcode tlp tlp-rdw thermald acpi acpid i2c-tools lm-sensors
safe_install xserver-xorg-input-libinput xserver-xorg-input-synaptics powertop brightnessctl
safe_install bluez bluez-tools network-manager-openvpn openssh-client usbutils pciutils
safe_install policykit-1 dbus-user-session acpi-call-dkms thinkfan

fwupdmgr refresh --force 2>/dev/null || true
fwupdmgr get-updates 2>/dev/null || true
fwupdmgr update -y 2>/dev/null || true

for svc in tlp thermald acpid bluetooth; do
    systemctl enable --now $svc 2>/dev/null || true
done

for mod in i2c-i801 i2c-dev psmouse hid_generic thinkpad_acpi thinkpad_ec; do
    modprobe $mod 2>/dev/null || true
    echo $mod >> /etc/modules-load.d/t480s.conf 2>/dev/null || true
done

sensors-detect --auto 2>/dev/null || true

cat > /etc/tlp.conf <<'EOF' 2>/dev/null || true
TLP_ENABLE=1
CPU_SCALING_GOVERNOR_ON_AC=performance
CPU_SCALING_GOVERNOR_ON_BAT=powersave
CPU_ENERGY_PERF_POLICY_ON_AC=performance
CPU_ENERGY_PERF_POLICY_ON_BAT=balance_power
CPU_BOOST_ON_AC=1
CPU_BOOST_ON_BAT=0
SCHED_POWERSAVE_ON_AC=0
SCHED_POWERSAVE_ON_BAT=1
RUNTIME_PM_ON_AC=on
RUNTIME_PM_ON_BAT=auto
USB_AUTOSUSPEND=1
DEVICES_TO_DISABLE_ON_STARTUP="bluetooth"
START_CHARGE_THRESH_BAT0=75
STOP_CHARGE_THRESH_BAT0=80
EOF

cat > /etc/thinkfan.conf <<'EOF' 2>/dev/null || true
hwmon /sys/class/hwmon/hwmon0/temp1_input
(0, 0, 55)
(1, 48, 60)
(2, 50, 61)
(3, 52, 63)
(4, 56, 65)
(5, 59, 66)
(7, 63, 32767)
EOF

systemctl enable --now thinkfan 2>/dev/null || true
systemctl restart tlp 2>/dev/null || true

echo "options thinkpad_acpi fan_control=1" > /etc/modprobe.d/thinkpad.conf 2>/dev/null || true

if [ -f /sys/class/backlight/intel_backlight/brightness ]; then
    chmod 666 /sys/class/backlight/intel_backlight/brightness 2>/dev/null || true
fi

echo "ThinkPad T480s Setup Completed - Taz"
echo "Reboot recommended for optimal performance"
exit 0
