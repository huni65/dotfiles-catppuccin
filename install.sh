#!/bin/bash
set -e

if [ "$EUID" -eq 0 ]; then
    echo "Do not run this script with sudo or as root! Run as your normal user: ./install.sh"
    exit 1
fi

DOTFILES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$DOTFILES_DIR"

echo "=== Arch Linux Installer ==="
echo "1. Laptop (AMD, SDDM scaling, Display config, Power/TPM tweaks)"
echo "2. Desktop (Interactive: CachyOS/NVIDIA 580xx, GameMode, hid_apple, Zapret)"
read -rp "Select device (1 or 2): " device

if [[ "$device" != "1" && "$device" != "2" ]]; then
    echo "Invalid selection. Exiting."
    exit 1
fi

echo "[1/10] Enabling [multilib], restoring mirrorlist, syncing databases..."
sudo sed -i '/^#\[multilib\]/,/^#Include/ s/^#//' /etc/pacman.conf
if [ -f "common/mirrorlist" ]; then
    sudo cp common/mirrorlist /etc/pacman.d/mirrorlist
fi
sudo pacman -Syy

echo "[2/10] Installing base packages..."
sudo pacman -S --needed --noconfirm - < common/packages-common.txt

echo "[3/10] Optional software..."
install_extra="n"
read -rp "Install extra apps (Steam, QEMU/KVM, Code OSS, Chromium, Telegram, VLC)? [y/N]: " install_extra
if [[ "$install_extra" =~ ^[Yy]$ ]] && [ -f "common/packages-extra.txt" ]; then
    sudo pacman -S --needed --noconfirm - < common/packages-extra.txt
fi

echo "[4/10] Configuring Flatpak..."
flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
if [ -f "common/packages-flatpak.txt" ] && grep -qvE '^\s*(#|$)' common/packages-flatpak.txt; then
    read -rp "Install Flatpak apps from packages-flatpak.txt (e.g. Vesktop)? [y/N]: " install_flatpaks
    if [[ "$install_flatpaks" =~ ^[Yy]$ ]]; then
        mapfile -t flatpak_apps < <(grep -vE '^\s*(#|$)' common/packages-flatpak.txt)
        for app in "${flatpak_apps[@]}"; do
            app="${app//[[:space:]]/}"
            [ -n "$app" ] && flatpak install -y flathub "$app"
        done
    fi
fi

echo "[5/10] Device-specific setup..."
if [ "$device" == "1" ]; then
    sudo pacman -S --needed --noconfirm - < laptop/packages-laptop.txt

    sudo mkdir -p /etc/sddm.conf.d /var/lib/sddm/.config
    sudo cp laptop/sddm/etc/* /etc/sddm.conf.d/ 2>/dev/null || true
    sudo cp laptop/sddm/var/kdeglobals /var/lib/sddm/.config/ 2>/dev/null || true
    sudo chown -R sddm:sddm /var/lib/sddm/.config

    if [ -d "laptop/kscreen" ] && [ -n "$(ls -A laptop/kscreen 2>/dev/null)" ]; then
        mkdir -p ~/.local/share/kscreen
        cp -r laptop/kscreen/* ~/.local/share/kscreen/
    fi

    sudo systemctl enable --now bluetooth power-profiles-daemon 2>/dev/null || true
    sudo systemctl mask systemd-tpm2-setup-early.service systemd-pcrproduct.service 'systemd-pcrlogin@.service' 2>/dev/null || true

elif [ "$device" == "2" ]; then
    sudo mkdir -p /etc/sddm.conf.d
    sudo cp desktop/sddm/etc/* /etc/sddm.conf.d/ 2>/dev/null || true

    read -rp "Setup CachyOS repo (low priority) + legacy NVIDIA 580xx drivers? [y/N]: " setup_nvidia
    if [[ "$setup_nvidia" =~ ^[Yy]$ ]]; then
        sudo pacman-key --keyserver keyserver.ubuntu.com --recv-keys F3B607488DB35A47
        sudo pacman-key --lsign-key F3B607488DB35A47
        if ! grep -q '^\[cachyos\]' /etc/pacman.conf; then
            printf '\n[cachyos]\nServer = https://mirror.cachyos.org/repo/$arch/$repo\n' | sudo tee -a /etc/pacman.conf > /dev/null
            sudo pacman -Sy --noconfirm cachyos-keyring cachyos-mirrorlist
            sudo sed -i 's|^Server = https://mirror.cachyos.org/repo/.*|Include = /etc/pacman.d/cachyos-mirrorlist|' /etc/pacman.conf
        fi
        sudo tee /etc/pacman.d/cachyos-mirrorlist > /dev/null << 'CMIR'
Server = https://mirror.cachyos.org/repo/$arch/$repo
Server = https://aur.cachyos.org/repo/$arch/$repo
Server = https://mirror.alwyzon.net/cachyos/repo/$arch/$repo
CMIR
        sudo pacman -Syy
        sudo pacman -S --needed --noconfirm - < desktop/packages-desktop.txt
    fi

    read -rp "Setup GameMode (+ NVIDIA PowerMizer tuning)? [y/N]: " setup_gamemode
    if [[ "$setup_gamemode" =~ ^[Yy]$ ]]; then
        sudo pacman -S --needed --noconfirm gamemode lib32-gamemode
        sudo usermod -aG gamemode "$USER"
        sudo tee /etc/gamemode.ini > /dev/null << 'GMCONF'
[general]
renice=10
inhibit_screensaver=1

[gpu]
apply_gpu_optimisations=accept-responsibility
gpu_device=0
nv_powermizer_mode=1
GMCONF
    fi

    read -rp "Apply Apple-style keyboard fix (hid_apple fnmode=2)? [y/N]: " setup_hid
    if [[ "$setup_hid" =~ ^[Yy]$ ]]; then
        echo "options hid_apple fnmode=2" | sudo tee /etc/modprobe.d/hid_apple.conf > /dev/null
        sudo mkinitcpio -P
    fi

    read -rp "Build & install zapret-rust into /opt/zapret? [y/N]: " setup_zapret
    if [[ "$setup_zapret" =~ ^[Yy]$ ]]; then
        sudo pacman -S --needed --noconfirm nftables rust
        rm -rf /tmp/zapret-rust-build
        git clone https://github.com/Sergeydigl3/zapret-discord-youtube-rust.git /tmp/zapret-rust-build
        (cd /tmp/zapret-rust-build && cargo build --release)
        sudo mkdir -p /opt/zapret
        sudo mv /tmp/zapret-rust-build/target/release/zapret-rust /opt/zapret/zapret-rust
        sudo chown -R "$USER:$USER" /opt/zapret
        sudo ln -sf /opt/zapret/zapret-rust /usr/local/bin/zapret
        rm -rf /tmp/zapret-rust-build
        read -rp "Remove Rust compiler (no longer needed after build)? [Y/n]: " remove_rust
        if [[ ! "$remove_rust" =~ ^[Nn]$ ]]; then
            sudo pacman -Rns --noconfirm rust || true
        fi
    fi
fi

echo "[6/10] Configuring core system services (SDDM, ZRAM, paccache, UFW, QEMU)..."
sudo -v
sudo mkdir -p /usr/share/icons/default
printf '[Icon Theme]\nInherits=catppuccin-mocha-dark-cursors\n' | sudo tee /usr/share/icons/default/index.theme > /dev/null

sudo systemctl enable sddm
sudo systemctl enable --now paccache.timer

sudo tee /etc/systemd/zram-generator.conf > /dev/null << 'ZRAM'
[zram0]
zram-size = ram / 2
compression-algorithm = zstd
ZRAM
sudo systemctl daemon-reload
sudo systemctl start systemd-zram-setup@zram0.service 2>/dev/null || true

sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow 1714:1764/tcp
sudo ufw allow 1714:1764/udp

if pacman -Q libvirt >/dev/null 2>&1; then
    mkdir -p ~/.local/share/libvirt/images ~/Documents/ISO
    if ! grep -q "^user = \"$USER\"" /etc/libvirt/qemu.conf; then
        printf '\nuser = "%s"\ngroup = "libvirt"\n' "$USER" | sudo tee -a /etc/libvirt/qemu.conf > /dev/null
    fi
    sudo systemctl enable --now libvirtd
    sudo usermod -aG libvirt "$USER"
    sudo ufw route allow in on virbr0
    sudo ufw route allow out on virbr0
    sudo ufw allow in on virbr0
    sudo sed -i -E 's|^#\s*net([./])ipv4([./])ip_forward=1|net/ipv4/ip_forward=1|' /etc/ufw/sysctl.conf
    sudo virsh net-autostart default 2>/dev/null || true
    sudo virsh net-start default 2>/dev/null || true
fi

sudo ufw --force enable
sudo systemctl enable --now ufw

echo "[7/10] Setting up Zsh, Powerlevel10k & Stow symlinks..."
if [ ! -d "$HOME/.powerlevel10k" ]; then
    git clone --depth=1 https://github.com/romkatv/powerlevel10k.git "$HOME/.powerlevel10k"
fi
sudo chsh -s /bin/zsh "$USER"

rm -rf ~/.zshrc ~/.p10k.zsh ~/.nanorc ~/.config/kitty ~/.config/micro ~/.config/fastfetch ~/.config/chromium-flags.conf ~/.config/"Code - OSS"/User/settings.json ~/.config/kwalletrc 2>/dev/null || true
[ -L ~/Pictures/Wallaper ] && rm -f ~/Pictures/Wallaper
[ -d ~/Pictures/Wallaper ] && [ ! -L ~/Pictures/Wallaper ] && rmdir ~/Pictures/Wallaper 2>/dev/null || true
mkdir -p ~/.config/micro ~/.config/"Code - OSS"/User

cd common
for pkg in zsh kitty micro chromium fastfetch code wallpapers kwallet nano; do
    if [ -d "$pkg" ]; then
        stow -R -t ~ "$pkg"
    fi
done
cd ..

echo "[8/10] Applying KDE Plasma theme (konsave)..."
sudo pacman -S --needed --noconfirm python-pipx
export PATH="$HOME/.local/bin:$PATH"
pipx install konsave 2>/dev/null || true
if [ -f "common/arch_plasma.knsv" ]; then
    konsave -r arch_plasma 2>/dev/null || true
    konsave -i common/arch_plasma.knsv
    konsave -a arch_plasma
    if [ -d "$HOME/.icons/catppuccin-mocha-dark-cursors" ]; then
        sudo rm -rf /usr/share/icons/catppuccin-mocha-dark-cursors
        sudo cp -a "$HOME/.icons/catppuccin-mocha-dark-cursors" /usr/share/icons/
    fi
fi

echo "[9/10] Configuring LibreWolf + KDE defaults..."
kwriteconfig6 --file kdeglobals --group General --key TerminalApplication "kitty"
kwriteconfig6 --file kdeglobals --group General --key TerminalService "kitty.desktop"
kwriteconfig6 --file kdeglobals --group General --key BrowserApplication "librewolf.desktop"

if [ -f "common/librewolf/policies.json" ]; then
    sudo mkdir -p /etc/librewolf/policies
    sudo cp common/librewolf/policies.json /etc/librewolf/policies/policies.json
fi

mkdir -p ~/.config
cat << 'MIME' > ~/.config/mimeapps.list
[Default Applications]
x-scheme-handler/http=librewolf.desktop
x-scheme-handler/https=librewolf.desktop
text/html=librewolf.desktop
application/xhtml+xml=librewolf.desktop
MIME
xdg-settings set default-web-browser librewolf.desktop 2>/dev/null || true
xdg-mime default librewolf.desktop x-scheme-handler/http x-scheme-handler/https text/html application/xhtml+xml 2>/dev/null || true

LW_DB=$(fd -HI '^places\.sqlite$' ~ 2>/dev/null | grep -i 'librewolf' | head -n 1 || true)
if [ -z "$LW_DB" ]; then
    librewolf --headless >/dev/null 2>&1 &
    LW_PID=$!
    for _ in $(seq 1 20); do
        LW_DB=$(fd -HI '^places\.sqlite$' ~ 2>/dev/null | grep -i 'librewolf' | head -n 1 || true)
        [ -n "$LW_DB" ] && break
        sleep 0.5
    done
    kill "$LW_PID" 2>/dev/null || true
    wait "$LW_PID" 2>/dev/null || true
fi

if [ -n "$LW_DB" ]; then
    LW_DIR=$(dirname "$LW_DB")
    LW_ROOT=$(dirname "$LW_DIR")
    cp common/librewolf/librewolf.overrides.cfg "$LW_ROOT/librewolf.overrides.cfg" 2>/dev/null || true
    cp common/librewolf/xulstore.json "$LW_DIR/" 2>/dev/null || true
    cp common/librewolf/search.json.mozlz4 "$LW_DIR/" 2>/dev/null || true
    if [ -d "common/librewolf/chrome" ]; then
        mkdir -p "$LW_DIR/chrome"
        cp -a common/librewolf/chrome/* "$LW_DIR/chrome/"
    fi
else
    echo "Warning: LibreWolf profile not created yet. Open LibreWolf once and copy common/librewolf/* manually."
fi

echo "[10/10] Installing Code OSS extensions (if Code OSS is installed)..."
if command -v code >/dev/null 2>&1 && [ -f "common/code-extensions.txt" ]; then
    grep -vE '^\s*(#|$)' common/code-extensions.txt | xargs -L 1 code --install-extension 2>/dev/null || true
fi

echo "=== Installation Completed! Please reboot. ==="
