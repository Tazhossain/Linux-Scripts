#!/bin/bash

CREDIT="Taz"
USER="${SUDO_USER:-$USER}"

if [ "$(id -u)" -ne 0 ]; then
    echo "❌ Run with sudo"
    exit 1
fi

detect_distro() {
    if command -v apt >/dev/null 2>&1; then echo "apt"; return; fi
    if command -v dnf >/dev/null 2>&1; then echo "dnf"; return; fi
    if command -v pacman >/dev/null 2>&1; then echo "pacman"; return; fi
    echo "unknown"
}

kill_fprintd() {
    sudo systemctl stop fprintd 2>/dev/null || true
    sudo systemctl disable fprintd 2>/dev/null || true
    sudo killall fprintd 2>/dev/null || true
    sudo pkill -9 fprintd 2>/dev/null || true
    sudo pkill -9 python3-validity 2>/dev/null || true
    sleep 3
}

remove_old() {
    echo "🗑️ Purging all old fingerprint packages..."
    kill_fprintd
    
    sudo apt-mark unhold fprintd libpam-fprintd fprintd-clients 2>/dev/null || true
    
    pkgs=(fprintd libpam-fprintd fprintd-clients python-validity python3-validity libfprint open-fprintd fprintd-doc)
    for p in "${pkgs[@]}"; do
        sudo apt remove --purge -y "$p" 2>/dev/null || true
        sudo apt purge -y "$p" 2>/dev/null || true
        sudo dnf remove -y "$p" 2>/dev/null || true
        sudo pacman -R --noconfirm "$p" 2>/dev/null || true
    done
    
    sudo apt autoremove -y 2>/dev/null || true
    sudo apt autoclean -y 2>/dev/null || true
    
    sudo rm -rf /var/lib/fprint 2>/dev/null || true
    sudo rm -rf /etc/fprintd.conf 2>/dev/null || true
    sudo rm -f /etc/apt/trusted.gpg.d/uunicorn* 2>/dev/null || true
    
    echo "✅ Old packages removed"
    sleep 2
}

fix_ppa_key() {
    echo "🔑 Fixing PPA key issues..."
    sudo rm -f /etc/apt/trusted.gpg.d/uunicorn* 2>/dev/null || true
    sudo apt-key del "3C622F9E" 2>/dev/null || true
}

install_pkgs() {
    d="$1"
    echo "📦 Installing python-validity packages..."
    
    if [ "$d" = "apt" ]; then
        fix_ppa_key
        
        sudo add-apt-repository -y ppa:uunicorn/open-fprintd
        sudo apt update
        
        sudo apt install -y open-fprintd fprintd-clients python3-validity || {
            echo "⚠️ Package conflict detected, trying alternative install..."
            sudo apt install -y --no-install-recommends open-fprintd python3-validity
            sudo apt install -y fprintd-clients || true
        }
        
    elif [ "$d" = "dnf" ]; then
        sudo dnf install -y fprintd fprintd-pam python3-validity
    elif [ "$d" = "pacman" ]; then
        sudo pacman -Sy --noconfirm fprintd python-validity
    fi
    
    kill_fprintd
    sudo systemctl daemon-reload
    sudo systemctl enable fprintd 2>/dev/null || true
    sudo systemctl start fprintd 2>/dev/null || true
    sleep 3
    
    if ! command -v fprintd-enroll >/dev/null 2>&1; then
        echo "❌ fprintd-enroll not found. Installation failed."
        return 1
    fi
    
    echo "✅ Packages installed successfully"
}

pam_enable_all() {
    echo "🔐 Configuring PAM for fingerprint auth..."
    
    files=(
        /etc/pam.d/common-auth
        /etc/pam.d/system-auth
        /etc/pam.d/sudo
        /etc/pam.d/sudo-i
        /etc/pam.d/su
        /etc/pam.d/su-l
        /etc/pam.d/login
        /etc/pam.d/lightdm
        /etc/pam.d/lightdm-autologin
        /etc/pam.d/lightdm-greeter
        /etc/pam.d/cinnamon-screensaver
        /etc/pam.d/gdm-password
        /etc/pam.d/gdm-fingerprint
        /etc/pam.d/polkit-1
    )
    
    for f in "${files[@]}"; do
        if [ -f "$f" ]; then
            sudo sed -i '/pam_fprintd.so/d' "$f"
            sudo sed -i '1iauth    sufficient    pam_fprintd.so' "$f"
        fi
    done
    
    sudo pam-auth-update --enable fingerprint 2>/dev/null || true
    echo "✅ PAM configured"
}

enroll_user() {
    u="$1"
    echo "🖐️ Enrolling fingerprint for $u..."
    
    if ! command -v fprintd-enroll >/dev/null 2>&1; then
        echo "❌ fprintd-enroll command not found. Install packages first."
        return 1
    fi
    
    kill_fprintd
    sudo systemctl start fprintd 2>/dev/null || true
    sleep 3
    
    sudo -u "$u" fprintd-delete "$u" 2>/dev/null || true
    sleep 1
    
    echo ""
    echo "👆 Press your finger on the sensor 5 times..."
    echo ""
    
    if ! sudo -u "$u" fprintd-enroll "$u"; then
        echo ""
        echo "❌ Enrollment failed. Retrying..."
        kill_fprintd
        sudo systemctl restart fprintd 2>/dev/null || true
        sleep 5
        sudo -u "$u" fprintd-enroll "$u" || {
            echo "❌ Enrollment failed again. Check if sensor is working."
            return 1
        }
    fi
    
    echo ""
    echo "✅ Fingerprint enrolled successfully!"
}

reset_fp() {
    u="$1"
    echo "🗑️ Deleting fingerprints for $u..."
    sudo -u "$u" fprintd-delete "$u" 2>/dev/null || true
    echo "✅ Fingerprints removed"
}

keyring_fix() {
    echo "🔑 Fixing keyring auto-unlock..."
    
    keyrings=(
        "/home/$USER/.local/share/keyrings/login.keyring"
        "/home/$USER/.local/share/keyrings/Default.keyring"
        "/home/$USER/.local/share/keyrings/default.keyring"
    )
    
    for db in "${keyrings[@]}"; do
        if [ -f "$db" ]; then
            sudo -u "$USER" rm -f "$db"
            echo "🗑️ Removed: $db"
        fi
    done
    
    sudo -u "$USER" rm -f "/home/$USER/.local/share/keyrings/"*.keyring 2>/dev/null || true
    
    echo ""
    echo "✅ Keyrings cleared!"
    echo "📝 IMPORTANT:"
    echo "   1. Logout now"
    echo "   2. Login with PASSWORD (not fingerprint)"
    echo "   3. This creates new keyring synced with your password"
    echo "   4. After that, fingerprint will auto-unlock keyring"
}

full_setup() {
    d="$1"
    echo "🔥 Starting full fingerprint setup..."
    echo ""
    
    remove_old
    if ! install_pkgs "$d"; then
        echo "❌ Installation failed. Aborting."
        exit 1
    fi
    
    pam_enable_all
    
    if ! enroll_user "$USER"; then
        echo "⚠️ Fingerprint enrollment failed but system is configured."
        echo "Run option 2 to try enrolling again."
    fi
    
    keyring_fix
    
    echo ""
    echo "✅ Setup complete!"
    echo "📝 Next steps:"
    echo "   1. Logout and login again"
    echo "   2. Test with: sudo ls"
    echo "   3. Lock screen should also use fingerprint"
}

menu() {
    d="$1"
    echo ""
    echo "🔥 Fingerprint Fixer - by $CREDIT 🔥"
    echo "===================================="
    echo "1) Full Setup (Clean Install)"
    echo "2) Enroll Fingerprint"
    echo "3) Remove Fingerprints"
    echo "4) Enroll Another User"
    echo "5) Fix Keyring Unlock"
    echo "6) Re-enable PAM Auth"
    echo "7) Exit"
    echo ""
    read -p "Choose: " c
    
    case $c in
        1) full_setup "$d";;
        2) enroll_user "$USER";;
        3) reset_fp "$USER";;
        4) read -p "Username: " usr; enroll_user "$usr";;
        5) keyring_fix;;
        6) pam_enable_all; echo "✅ PAM re-enabled";;
        7) exit 0;;
        *) echo "Invalid choice"; exit 1;;
    esac
}

d=$(detect_distro)
if [ "$d" = "unknown" ]; then
    echo "❌ Unsupported distro"
    exit 1
fi

menu "$d"
echo ""
echo "Done by $CREDIT 🔥"
