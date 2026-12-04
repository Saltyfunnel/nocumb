#!/usr/bin/env bash
# install.sh
#
# Fresh minimal Arch install -> Umbriel compositor + Noctalia v5 desktop shell.
# Packages live in packages/*.txt, configs in config/ and system/.
#
# Options (environment variables):
#   REVIEW=1                    let pacman/yay prompt instead of --noconfirm
#   GPU=amd|nvidia|intel|none   override GPU detection (auto-detected by default)
#   FORCE_CONFIG=1              back up existing configs (.bak) and overwrite them
#   GREETER=1                   install and enable greetd + cage Noctalia greeter (default: 1)

set -euo pipefail

if [[ $EUID -eq 0 ]]; then
    echo "Run this as your normal user, not root." >&2
    exit 1
fi

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$HOME/.cache/noctalia-install"
XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
GREETER="${GREETER:-1}"
mkdir -p "$BUILD_DIR"

CONFIRM="--noconfirm"
[[ "${REVIEW:-0}" == "1" ]] && CONFIRM=""

# --- helpers ---

install_pacman() {
    [[ $# -eq 0 ]] && return 0
    sudo pacman -S --needed $CONFIRM "$@"
}

install_aur() {
    [[ $# -eq 0 ]] && return 0
    yay -S --needed $CONFIRM "$@"
}

# Read a package list: one package per line, '#' starts a comment.
read_list() {
    local file="$1"
    [[ -f "$file" ]] || return 0
    sed 's/#.*//; s/^[[:space:]]*//; s/[[:space:]]*$//' "$file" | grep -v '^$' || true
}

# Install packages from a list: official repo packages via pacman, AUR via yay.
install_list() {
    local file="$1"
    [[ -f "$file" ]] || return 0
    local pkgs repo_pkgs=() aur_pkgs=() pkg
    mapfile -t pkgs < <(read_list "$file")
    [[ ${#pkgs[@]} -eq 0 ]] && return 0

    for pkg in "${pkgs[@]}"; do
        if pacman -Si "$pkg" &>/dev/null; then
            repo_pkgs+=("$pkg")
        else
            aur_pkgs+=("$pkg")
        fi
    done

    install_pacman "${repo_pkgs[@]}"
    install_aur "${aur_pkgs[@]}"
}

# Copy a file, never clobbering an existing different one unless FORCE_CONFIG=1.
deploy() {
    local src="$1" dest="$2"
    mkdir -p "$(dirname "$dest")"
    if [[ -e "$dest" ]]; then
        cmp -s "$src" "$dest" && return 0
        if [[ "${FORCE_CONFIG:-0}" == "1" ]]; then
            mv "$dest" "$dest.bak"
            echo "    Backed up $dest to $dest.bak"
        else
            echo "    Skipped (exists): $dest"
            return 0
        fi
    fi
    cp "$src" "$dest"
    echo "    Installed: $dest"
}

# --- 0. pacman + base ---

echo "==> pacman.conf tweaks (Color, ParallelDownloads, ILoveCandy, multilib for Steam)"
sudo sed -i 's/^#Color/Color/; s/^#\?ParallelDownloads = .*/ParallelDownloads = 10/' /etc/pacman.conf
grep -q '^ILoveCandy' /etc/pacman.conf || sudo sed -i '/^\[options\]/a ILoveCandy' /etc/pacman.conf
sudo sed -i '/^#\[multilib\]/,/^#Include/ s/^#//' /etc/pacman.conf

echo "==> Full system update"
sudo pacman -Syu $CONFIRM

echo "==> Base build tools + keyring"
install_pacman base-devel git go pciutils gnome-keyring libsecret

if ! command -v yay &>/dev/null; then
    echo "==> Bootstrapping yay from source"
    rm -rf "$BUILD_DIR/yay"
    git clone --depth=1 https://aur.archlinux.org/yay.git "$BUILD_DIR/yay"
    (cd "$BUILD_DIR/yay" && makepkg -si --noconfirm)
fi

# --- 1. GPU detection (GPU-agnostic with manual override) ---

detect_gpu() {
    local info
    info="$(lspci -nn | grep -Ei 'vga|3d|display' || true)"
    if grep -qi 'nvidia' <<<"$info"; then echo nvidia
    elif grep -Eqi 'amd|ati|radeon' <<<"$info"; then echo amd
    elif grep -qi 'intel' <<<"$info"; then echo intel
    else echo none
    fi
}

GPU="${GPU:-$(detect_gpu)}"
echo "==> GPU: $GPU"

GPU_PKGS=(mesa)
case "$GPU" in
    amd)    GPU_PKGS+=(vulkan-radeon lib32-mesa lib32-vulkan-radeon) ;;
    nvidia) GPU_PKGS+=(nvidia-open-dkms nvidia-utils lib32-nvidia-utils libva-nvidia-driver linux-headers) ;;
    intel)  GPU_PKGS+=(vulkan-intel lib32-mesa lib32-vulkan-intel intel-media-driver) ;;
    none)   echo "    No GPU matched, installing mesa only." ;;
esac

# --- 2. Packages ---

echo "==> Graphics drivers"
install_pacman "${GPU_PKGS[@]}"

echo "==> Umbriel, Noctalia, portals, terminal"
install_list "$REPO_DIR/packages/shell.txt"

echo "==> Core apps and system utilities"
install_list "$REPO_DIR/packages/base.txt"

echo "==> Apps"
install_list "$REPO_DIR/packages/apps.txt"

# --- 3. Configs ---

echo "==> Deploying configs from config/"
if [[ -d "$REPO_DIR/config" ]]; then
    while IFS= read -r -d '' f; do
        rel="${f#"$REPO_DIR/config/"}"
        deploy "$f" "$XDG_CONFIG_HOME/$rel"
    done < <(find "$REPO_DIR/config" -type f -print0)
fi

# --- 4. Keyring PAM + Greeter (greetd + cage + noctalia) ---

echo "==> Configuring PAM keyring unlock"
for pam_file in /etc/pam.d/login /etc/pam.d/greetd; do
    if [[ -f "$pam_file" ]]; then
        sudo cp -n "$pam_file" "$pam_file.bak" 2>/dev/null || true
        grep -q 'pam_gnome_keyring.so' "$pam_file" || \
            echo 'auth       optional     pam_gnome_keyring.so' | sudo tee -a "$pam_file" >/dev/null
        grep -q 'pam_gnome_keyring.so.*auto_start' "$pam_file" || \
            echo 'session    optional     pam_gnome_keyring.so auto_start' | sudo tee -a "$pam_file" >/dev/null
    fi
done

if [[ "$GREETER" == "1" ]]; then
    echo "==> Noctalia greeter (greetd + cage)"
    install_pacman greetd cage
    sudo mkdir -p /etc/greetd
    if [[ -f "$REPO_DIR/system/greetd/config.toml" ]]; then
        sudo cp "$REPO_DIR/system/greetd/config.toml" /etc/greetd/config.toml
    else
        sudo tee /etc/greetd/config.toml >/dev/null <<'EOF'
[terminal]
vt = 1

[default_session]
# If cage fails with GPU errors (e.g. in a VM), try:
#   command = "env WLR_RENDERER=pixman cage -s -- noctalia --greeter"
command = "cage -s -- noctalia --greeter"
user = "greeter"
EOF
    fi
    id greeter &>/dev/null && sudo usermod -aG video,render,input greeter 2>/dev/null || true
    sudo systemctl disable --now sddm gdm lightdm 2>/dev/null || true
    sudo systemctl enable greetd
else
    echo "==> Skipping greeter (GREETER=0). Log in on a TTY and run 'umbriel'."
fi

# --- 5. Wallpapers ---

WALLPAPER_REPO="${WALLPAPER_REPO:-https://github.com/Saltyfunnel/Wallpapers.git}"
WALLPAPER_SRC="$HOME/.local/share/wallpapers"
WALLPAPER_DEST="$HOME/Pictures/Wallpapers"

echo "==> Wallpapers"
if [[ ! -d "$WALLPAPER_SRC/.git" ]]; then
    git clone --depth=1 "$WALLPAPER_REPO" "$WALLPAPER_SRC" || true
fi

if [[ -d "$WALLPAPER_SRC" ]]; then
    mkdir -p "$WALLPAPER_DEST"
    (
        cd "$WALLPAPER_SRC"
        find . -path ./.git -prune -o -type f \
            \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) -print0 \
            | xargs -0 -r cp --update=none --parents -t "$WALLPAPER_DEST"
    )
fi

# --- 6. Browser, Spotify + Spicetify ---

echo "==> Default browser (Firefox)"
xdg-settings set default-web-browser firefox.desktop 2>/dev/null || true

echo "==> Spotify + Spicetify"
if install_aur spotify spicetify-cli; then
    sudo chmod a+wr /opt/spotify 2>/dev/null || true
    sudo chmod -R a+wr /opt/spotify/Apps 2>/dev/null || true

    mkdir -p "$XDG_CONFIG_HOME/spotify"
    [[ -e "$XDG_CONFIG_HOME/spotify/prefs" ]] || touch "$XDG_CONFIG_HOME/spotify/prefs"

    spicetify backup apply \
        || echo "    WARN: spicetify apply failed. Launch Spotify once, then run 'spicetify backup apply'."
else
    echo "    WARN: Spotify or Spicetify installation failed."
fi

# --- 7. GTK / icon defaults + file manager ---

echo "==> GTK / icon theme defaults"
gsettings set org.gnome.desktop.interface gtk-theme 'adw-gtk3' \
    || echo "    WARN: gsettings failed. After first login run the gsettings lines in this script."
gsettings set org.gnome.desktop.interface icon-theme 'Papirus-Dark' || true
gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark' || true
xdg-mime default dev.noctalia.luciole.desktop inode/directory || true

# --- 8. Services ---

echo "==> Enabling system services"
sudo systemctl enable --now NetworkManager bluetooth power-profiles-daemon

# --- 9. Default shell ---

if [[ "$(getent passwd "$USER" | cut -d: -f7)" != "/usr/bin/fish" ]]; then
    echo "==> Setting fish as default shell"
    chsh -s /usr/bin/fish
fi

xdg-user-dirs-update

# --- 10. Sanity check ---

if ! ls /usr/share/wayland-sessions 2>/dev/null | grep -qi umbriel; then
    echo
    echo "    WARN: no Umbriel entry in /usr/share/wayland-sessions."
    echo "    A greeter won't list it until a umbriel.desktop session file exists."
fi

echo
echo "==> Installation complete! Reboot to log in via the greeter and start Noctalia."
echo
echo "Keybinds: Super+Return terminal, Super+E Luciole, Super+B Firefox, Super+C Zed,"
echo "Super+S Spotify, Super (tap) or Super+Space launcher, Super+O overview,"
echo "Super+H/J/K/L focus, Super+1..9 workspaces, Super+F fullscreen, Super+Q close,"
echo "Super+Escape power menu, Super+Ctrl+Escape quit session."
echo "Edit ~/.config/umbriel/config.toml for more ('umbriel msg --help' lists actions)."
echo
echo "After first login:"
echo "  - Noctalia Settings -> Color Scheme -> Templates: toggle on GTK, Qt and Papirus icons"
echo "  - Noctalia Settings -> Umbriel -> Overview: enable type-to-launch if you want it"
echo "  - qt6ct: Color Scheme tab -> pick 'noctalia' -> Apply; Icon Theme tab -> Papirus-Dark"
