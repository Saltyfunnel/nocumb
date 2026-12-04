#!/usr/bin/env bash
# install.sh
#
# Fresh minimal Arch install -> Umbriel compositor + Noctalia v5 desktop shell.
# Official repo packages install via pacman; AUR/source packages use yay.
#
# Options (environment variables):
#   REVIEW=1                    let pacman/yay prompt instead of --noconfirm
#   GPU=amd|nvidia|intel|none   override GPU detection
#   FORCE_CONFIG=1              back up existing configs (.bak) and overwrite them
#   GREETER=1                   also install and enable greetd + noctalia-greeter

set -euo pipefail

if [[ $EUID -eq 0 ]]; then
    echo "Run this as your normal user, not root." >&2
    exit 1
fi

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="$HOME/.cache/noctalia-install"
XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
mkdir -p "$BUILD_DIR"

PACMAN_FLAGS=(-Syu --needed)
YAY_FLAGS=(-S --needed)
if [[ "${REVIEW:-0}" != "1" ]]; then
    PACMAN_FLAGS+=(--noconfirm)
    YAY_FLAGS+=(--noconfirm)
fi

# --- helpers ---

# Read a package list: one package per line, '#' starts a comment.
read_list() {
    local file="$1"
    [[ -f "$file" ]] || return 0
    sed 's/#.*//; s/^[[:space:]]*//; s/[[:space:]]*$//' "$file" | grep -v '^$' || true
}

# Partition a list into official repo packages and AUR (-git or explicit aur: prefix) packages.
split_pkgs() {
    local -n out_repo=$1
    local -n out_aur=$2
    shift 2
    local pkg
    for pkg in "$@"; do
        if [[ "$pkg" == aur:* ]]; then
            out_aur+=("${pkg#aur:}")
        elif [[ "$pkg" == *-git ]]; then
            out_aur+=("$pkg")
        else
            out_repo+=("$pkg")
        fi
    done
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

# --- 0. pacman.conf tweaks ---

echo "==> pacman.conf tweaks (Color, ParallelDownloads, ILoveCandy, multilib)"
sudo sed -i 's/^#Color/Color/; s/^#ParallelDownloads = .*/ParallelDownloads = 10/' /etc/pacman.conf
grep -q '^ILoveCandy' /etc/pacman.conf || sudo sed -i '/^\[options\]/a ILoveCandy' /etc/pacman.conf
sudo sed -i '/^#\[multilib\]/,/^#Include/ s/^#//' /etc/pacman.conf

# --- 1. GPU detection ---

detect_gpu() {
    local info
    info="$(lspci -nn 2>/dev/null | grep -Ei 'vga|3d|display' || true)"
    if grep -qi 'nvidia' <<<"$info"; then echo nvidia
    elif grep -Eqi 'amd|ati|radeon' <<<"$info"; then echo amd
    elif grep -qi 'intel' <<<"$info"; then echo intel
    else echo none
    fi
}

GPU="${GPU:-$(detect_gpu)}"
echo "==> GPU: $GPU"

GPU_PKGS=(mesa pciutils)
case "$GPU" in
    amd)    GPU_PKGS+=(vulkan-radeon lib32-mesa lib32-vulkan-radeon) ;;
    nvidia) GPU_PKGS+=(nvidia-open-dkms nvidia-utils lib32-nvidia-utils libva-nvidia-driver linux-headers) ;;
    intel)  GPU_PKGS+=(vulkan-intel lib32-mesa lib32-vulkan-intel intel-media-driver) ;;
    none)   echo "    No GPU matched, installing mesa only." ;;
esac

# --- 2. Collect and install packages ---

ALL_LIST_PKGS=()
for list_file in "$REPO_DIR/packages/shell.txt" "$REPO_DIR/packages/base.txt" "$REPO_DIR/packages/apps.txt"; do
    while IFS= read -r line; do
        ALL_LIST_PKGS+=("$line")
    done < <(read_list "$list_file")
done

# Ensure noctalia uses official [extra] package unless explicitly overridden as noctalia-git
REPO_PKGS=("${GPU_PKGS[@]}")
AUR_PKGS=()
split_pkgs REPO_PKGS AUR_PKGS "${ALL_LIST_PKGS[@]}"

if [[ "${GREETER:-0}" == "1" ]]; then
    REPO_PKGS+=(greetd noctalia-greeter)
fi

if [[ ${#AUR_PKGS[@]} -gt 0 ]]; then
    REPO_PKGS+=(base-devel git go)
fi

echo "==> Updating system and installing official packages (${#REPO_PKGS[@]})"
sudo pacman "${PACMAN_FLAGS[@]}" "${REPO_PKGS[@]}"

if [[ ${#AUR_PKGS[@]} -gt 0 ]]; then
    if ! command -v yay &>/dev/null; then
        echo "==> Bootstrapping yay"
        rm -rf "$BUILD_DIR/yay"
        git clone --depth=1 https://aur.archlinux.org/yay.git "$BUILD_DIR/yay"
        (cd "$BUILD_DIR/yay" && makepkg -si --noconfirm)
    fi
    echo "==> Installing AUR packages (${#AUR_PKGS[@]})"
    yay "${YAY_FLAGS[@]}" "${AUR_PKGS[@]}"
fi

# --- 3. Configs ---

echo "==> Deploying configs from config/"
while IFS= read -r -d '' f; do
    rel="${f#"$REPO_DIR/config/"}"
    deploy "$f" "$XDG_CONFIG_HOME/$rel"
done < <(find "$REPO_DIR/config" -type f -print0)

# --- 4. Optional greeter (greetd + noctalia-greeter) ---

if [[ "${GREETER:-0}" == "1" ]]; then
    echo "==> Configuring greetd"
    sudo mkdir -p /etc/greetd
    if [[ -f "$REPO_DIR/system/greetd/config.toml" ]]; then
        sudo cp "$REPO_DIR/system/greetd/config.toml" /etc/greetd/config.toml
    fi
    id greeter &>/dev/null && sudo usermod -aG video greeter || true
    sudo systemctl disable --now sddm gdm lightdm 2>/dev/null || true
    sudo systemctl enable greetd
else
    echo "==> Skipping greeter (set GREETER=1 to enable). Log in on a TTY and run 'umbriel'."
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

if command -v spotify &>/dev/null && command -v spicetify &>/dev/null; then
    echo "==> Configuring Spicetify"
    sudo chmod a+wr /opt/spotify
    sudo chmod -R a+wr /opt/spotify/Apps
    mkdir -p "$XDG_CONFIG_HOME/spotify"
    [[ -e "$XDG_CONFIG_HOME/spotify/prefs" ]] || touch "$XDG_CONFIG_HOME/spotify/prefs"
    spicetify backup apply \
        || echo "    WARN: spicetify apply failed. Launch Spotify once, then run 'spicetify backup apply'."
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
echo "==> Installation complete! Reboot, log in on a TTY and run 'umbriel'."
