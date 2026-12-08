#!/usr/bin/env bash
# =============================================================================
# arch-auto-setup.sh — Automated Arch Linux System & Desktop Provisioning
# =============================================================================
# Reproduces the audited Arch Linux system, packages, services & hotplug setup:
#   - System configuration: pacman.conf, timezone, locale, keymap, user groups, LightDM
#   - Categorized official pacman packages + optional AUR helper hook
#   - System & user systemd services
#   - JetBrainsMono Nerd Font (official [extra] package with tarball fallback)
#   - 100% standalone external monitor hotplug daemon & config
#     (~/.local/bin/monitor-hotplug.sh + ~/.config/monitor-hotplug.conf)
#
# Intentionally excluded:
#   - User dotfiles (Bash, Xsession, Fcitx5, Picom, Rofi, i3, Polybar — bring your own)
#   - Any personal secrets, Wi-Fi PSKs, SSH keys, shell history, or wallpapers
#
# Reference Hardware Profile (audited):
#   - CPU/GPU: Intel Core i5-5300U / Intel HD Graphics 5500 (Broadwell-U)
#   - Boot:    GRUB + EFI (efibootmgr), intel-ucode
#   - Display: LightDM + i3-wm + Picom (GLX) + Rofi + dmenu + feh
# =============================================================================

set -euo pipefail

# -----------------------------------------------------------------------------
# Customizable System Settings
# -----------------------------------------------------------------------------
TIMEZONE="Asia/Ho_Chi_Minh"
LOCALE="en_US.UTF-8"
KEYMAP=""                     # Empty = Arch default (US layout; #KEYMAP=us)
TARGET_HOSTNAME="dellarch"    # Applied only if /etc/hostname is missing/empty
USER_GROUPS=("wheel" "audio" "video")
NERD_FONT_FALLBACK_VER="v3.3.0"

# -----------------------------------------------------------------------------
# Categorized Official Pacman Packages (from audited `pacman -Qqen`)
# Customize any group below before running.
# -----------------------------------------------------------------------------
PKGS_KERNEL_BOOT=(
    base
    linux
    linux-headers
    linux-firmware
    linux-firmware-intel
    intel-ucode
    grub
    efibootmgr
)

PKGS_SYSTEM=(
    base-devel
    sudo
    git
    curl
    wget
    vim
    nano
    htop
    btop
    reflector
    xdg-utils
    acpi
    acpid
    tlp
    upower
    # python-gobject  # Optional: only required for GTK3 Python applets
)

PKGS_XORG_GPU=(
    xorg-server
    xorg-xinit
    xorg-xrandr
    xorg-xsetroot
    mesa
    vulkan-intel
    intel-media-driver
)

PKGS_AUDIO_NET=(
    pulseaudio
    alsa-utils
    pavucontrol
    bluez
    bluez-utils
    networkmanager
    iwd
)

PKGS_DESKTOP=(
    i3-wm
    picom
    rofi
    dmenu
    feh
    lightdm
    lightdm-gtk-greeter
    polybar
    
    # i3status  # Optional: install if you uncomment the bar {} block in i3/config
)

PKGS_IME=(
    fcitx5
    fcitx5-bamboo
    fcitx5-unikey
    fcitx5-configtool
    fcitx5-gtk
    fcitx5-qt
)

PKGS_FONTS=(
    ttf-jetbrains-mono-nerd
)

PKGS_APPS=(
    alacritty
    firefox
    code
)

# Optional AUR packages (audited system had 0 foreign packages; add yours here)
PKGS_AUR=()

# -----------------------------------------------------------------------------
# Enabled Systemd Units (from audited system)
# -----------------------------------------------------------------------------
SYSTEM_SERVICES=(
    lightdm.service
    NetworkManager.service
    NetworkManager-dispatcher.service
    NetworkManager-wait-online.service
    bluetooth.service
    tlp.service
)

USER_SERVICES=(
    pulseaudio.socket
    pipewire.socket
    p11-kit-server.socket
)

# -----------------------------------------------------------------------------
# Runtime Flags & State
# -----------------------------------------------------------------------------
DRY_RUN=0
SKIP_SYSTEM=0
SKIP_PACKAGES=0
SKIP_SERVICES=0
ONLY_HOTPLUG=0

TIMESTAMP="$(date '+%Y%m%d-%H%M%S')"
FILES_WRITTEN=0
FILES_UNCHANGED=0
FILES_BACKED_UP=0

# Resolve target user & home directory safely (honors HOME=/tmp/... overrides)
if [[ "${EUID}" -eq 0 && -n "${SUDO_USER:-}" && "${HOME}" == "/root" ]]; then
    TARGET_USER="${SUDO_USER}"
    TARGET_HOME="$(getent passwd "${SUDO_USER}" | cut -d: -f6)"
else
    TARGET_USER="$(id -un)"
    TARGET_HOME="${HOME}"
fi

# -----------------------------------------------------------------------------
# Colored Output Helpers
# -----------------------------------------------------------------------------
if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    C_RESET=$'\033[0m'
    C_BOLD=$'\033[1m'
    C_GOLD=$'\033[38;5;222m'
    C_CYAN=$'\033[38;5;117m'
    C_GREEN=$'\033[38;5;114m'
    C_YELLOW=$'\033[38;5;221m'
    C_RED=$'\033[38;5;210m'
    C_DIM=$'\033[38;5;244m'
else
    C_RESET="" C_BOLD="" C_GOLD="" C_CYAN="" C_GREEN="" C_YELLOW="" C_RED="" C_DIM=""
fi

section() {
    printf '\n%s%s==> %s%s\n' "${C_BOLD}" "${C_GOLD}" "$*" "${C_RESET}"
}

info() {
    printf '  %s[INFO]%s %s\n' "${C_CYAN}" "${C_RESET}" "$*"
}

ok() {
    printf '  %s[ OK ]%s %s\n' "${C_GREEN}" "${C_RESET}" "$*"
}

warn() {
    printf '  %s[WARN]%s %s\n' "${C_YELLOW}" "${C_RESET}" "$*"
}

err() {
    printf '  %s[ERR ]%s %s\n' "${C_RED}" "${C_RESET}" "$*" >&2
}

dry() {
    printf '  %s[DRY ]%s %s\n' "${C_DIM}" "${C_RESET}" "$*"
}

usage() {
    cat <<'EOF'
Usage: arch-auto-setup.sh [OPTIONS]

Automated Arch Linux system, package, service & standalone monitor hotplug setup.
Does not sync or overwrite user dotfiles — bring your own dotfiles.
Idempotent by design: existing modified files are backed up with a timestamp
before being overwritten.

Options:
  --dry-run         Show every action without modifying files, packages, or services
  --skip-system     Skip /etc system configuration, LightDM check, and user groups
  --skip-packages   Skip pacman / AUR package installation and font downloads
  --skip-services   Skip enabling system and user systemd services
  --only-hotplug    Only install ~/.local/bin/monitor-hotplug.sh and
                    ~/.config/monitor-hotplug.conf into $HOME
                    (no sudo, no pacman, no systemctl; ideal for isolated testing)
  -h, --help        Display this help message and exit

Examples:
  ./arch-auto-setup.sh --dry-run
  ./arch-auto-setup.sh --only-hotplug
  HOME=/tmp/test-home ./arch-auto-setup.sh --only-hotplug
  ./arch-auto-setup.sh --skip-system --skip-services
  ./arch-auto-setup.sh
EOF
}

parse_args() {
    while (( $# > 0 )); do
        case "$1" in
            --dry-run)
                DRY_RUN=1
                ;;
            --skip-system)
                SKIP_SYSTEM=1
                ;;
            --skip-packages)
                SKIP_PACKAGES=1
                ;;
            --skip-services)
                SKIP_SERVICES=1
                ;;
            --only-hotplug)
                ONLY_HOTPLUG=1
                SKIP_SYSTEM=1
                SKIP_PACKAGES=1
                SKIP_SERVICES=1
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                err "Unknown option: $1"
                printf '\n' >&2
                usage >&2
                exit 2
                ;;
        esac
        shift
    done
}

# -----------------------------------------------------------------------------
# Execution & File-Writing Helpers
# -----------------------------------------------------------------------------
run_cmd() {
    if (( DRY_RUN == 1 )); then
        dry "Would run: $*"
        return 0
    fi
    "$@"
}

run_root() {
    if (( DRY_RUN == 1 )); then
        dry "Would run (root): $*"
        return 0
    fi
    if [[ "${EUID}" -eq 0 ]]; then
        "$@"
    else
        sudo "$@"
    fi
}

ensure_sudo() {
    if (( DRY_RUN == 1 || ONLY_HOTPLUG == 1 )); then
        return 0
    fi
    if (( SKIP_SYSTEM == 1 && SKIP_PACKAGES == 1 && SKIP_SERVICES == 1 )); then
        return 0
    fi
    if [[ "${EUID}" -ne 0 ]]; then
        if ! command -v sudo >/dev/null 2>&1; then
            err "sudo is required for system/package/service steps (or re-run with --only-hotplug)."
            exit 1
        fi
        info "Requesting sudo privileges for system, package, and service steps..."
        sudo -v
    fi
}

# Write a user file from stdin safely with timestamped backup on change.
# Usage: write_user_file <dest_path> [mode] <<'EOF' ... EOF
write_user_file() {
    local dest="$1"
    local mode="${2:-0644}"
    local tmp_file dir backup_path

    tmp_file="$(mktemp)"
    cat > "${tmp_file}"

    if (( DRY_RUN == 1 )); then
        if [[ -f "${dest}" ]]; then
            if cmp -s "${tmp_file}" "${dest}"; then
                dry "Unchanged: ${dest}"
            else
                dry "Would backup ${dest} -> ${dest}.bak.${TIMESTAMP} and write (${mode})"
            fi
        else
            dry "Would create: ${dest} (${mode})"
        fi
        rm -f "${tmp_file}"
        return 0
    fi

    dir="$(dirname "${dest}")"
    mkdir -p "${dir}"

    if [[ -f "${dest}" ]]; then
        if cmp -s "${tmp_file}" "${dest}"; then
            chmod "${mode}" "${dest}"
            rm -f "${tmp_file}"
            FILES_UNCHANGED=$((FILES_UNCHANGED + 1))
            ok "Unchanged: ${dest}"
            return 0
        fi
        backup_path="${dest}.bak.${TIMESTAMP}"
        cp -a "${dest}" "${backup_path}"
        FILES_BACKED_UP=$((FILES_BACKED_UP + 1))
        warn "Backed up existing file: ${backup_path}"
    fi

    mv -f "${tmp_file}" "${dest}"
    chmod "${mode}" "${dest}"
    if [[ "${EUID}" -eq 0 && -n "${SUDO_USER:-}" && "${TARGET_USER}" != "root" ]]; then
        chown "${TARGET_USER}:${TARGET_USER}" "${dest}" 2>/dev/null || true
    fi
    FILES_WRITTEN=$((FILES_WRITTEN + 1))
    ok "Wrote: ${dest} (${mode})"
}

# -----------------------------------------------------------------------------
# Phase 1: System Tuning & Configuration (/etc/*)
# -----------------------------------------------------------------------------
configure_pacman() {
    section "Configuring /etc/pacman.conf"
    local conf="/etc/pacman.conf"

    if (( DRY_RUN == 1 )); then
        dry "Would ensure CheckSpace and ParallelDownloads = 5 are enabled in ${conf}"
        dry "Would verify [core] and [extra] repositories are enabled in ${conf}"
        return 0
    fi

    if [[ ! -f "${conf}" ]]; then
        warn "${conf} not found; skipping pacman.conf tuning."
        return 0
    fi

    run_root cp -a "${conf}" "${conf}.bak.${TIMESTAMP}"

    # Match audited pacman.conf options: CheckSpace + ParallelDownloads = 5
    run_root sed -i \
        -e 's/^#CheckSpace$/CheckSpace/' \
        -e 's/^#ParallelDownloads = .*/ParallelDownloads = 5/' \
        -e 's/^ParallelDownloads = .*/ParallelDownloads = 5/' \
        "${conf}"

    if ! grep -Eq '^[[:space:]]*ParallelDownloads[[:space:]]*=' "${conf}"; then
        run_root sed -i '/^\[options\]/a ParallelDownloads = 5' "${conf}"
    fi

    ok "Updated ${conf} (CheckSpace, ParallelDownloads = 5; backup: ${conf}.bak.${TIMESTAMP})"
}

configure_locale_time_host() {
    section "Configuring Timezone, Locale, Keymap & Hostname"

    # Timezone
    if [[ -f "/usr/share/zoneinfo/${TIMEZONE}" ]]; then
        run_root ln -sf "/usr/share/zoneinfo/${TIMEZONE}" /etc/localtime
        if command -v hwclock >/dev/null 2>&1; then
            run_root hwclock --systohc || warn "hwclock --systohc skipped (virtualized or no RTC)"
        fi
        ok "Timezone set to ${TIMEZONE}"
    else
        warn "Zoneinfo file /usr/share/zoneinfo/${TIMEZONE} not found; skipping timezone."
    fi

    # Locale (/etc/locale.gen & /etc/locale.conf)
    if (( DRY_RUN == 1 )); then
        dry "Would enable '${LOCALE} UTF-8' in /etc/locale.gen and run locale-gen"
        dry "Would write LANG=${LOCALE} to /etc/locale.conf"
    else
        if [[ -f /etc/locale.gen ]]; then
            run_root sed -i "s/^#${LOCALE} UTF-8/${LOCALE} UTF-8/" /etc/locale.gen
            if ! grep -Eq "^${LOCALE} UTF-8" /etc/locale.gen; then
                printf '%s UTF-8\n' "${LOCALE}" | run_root tee -a /etc/locale.gen >/dev/null
            fi
            run_root locale-gen
        fi
        printf 'LANG=%s\n' "${LOCALE}" | run_root tee /etc/locale.conf >/dev/null
        ok "Locale configured: ${LOCALE}"
    fi

    # Keymap (/etc/vconsole.conf — audited system uses stock default US keymap)
    if [[ -n "${KEYMAP}" ]]; then
        if (( DRY_RUN == 1 )); then
            dry "Would write KEYMAP=${KEYMAP} to /etc/vconsole.conf"
        else
            printf 'KEYMAP=%s\n' "${KEYMAP}" | run_root tee /etc/vconsole.conf >/dev/null
            ok "Keymap configured: ${KEYMAP}"
        fi
    else
        info "Keymap: keeping Arch default US layout (matches audited /etc/vconsole.conf)"
    fi

    # Hostname (only populate if /etc/hostname is missing or empty)
    if [[ -n "${TARGET_HOSTNAME}" ]]; then
        if [[ ! -s /etc/hostname ]]; then
            if (( DRY_RUN == 1 )); then
                dry "Would set /etc/hostname to ${TARGET_HOSTNAME}"
            else
                printf '%s\n' "${TARGET_HOSTNAME}" | run_root tee /etc/hostname >/dev/null
                ok "Hostname set to ${TARGET_HOSTNAME}"
            fi
        else
            info "Keeping existing /etc/hostname ($(cat /etc/hostname 2>/dev/null || echo 'set'))"
        fi
    fi

    # Note: Audited /etc/X11/xorg.conf.d/, /etc/udev/rules.d/, /etc/modprobe.d/,
    # /etc/sysctl.d/, /etc/NetworkManager/conf.d/, and /etc/environment were all
    # stock/empty — no custom /etc drop-ins are required.
}

configure_lightdm() {
    section "Verifying LightDM & GTK Greeter Configuration"
    local ldm_conf="/etc/lightdm/lightdm.conf"

    if (( DRY_RUN == 1 )); then
        dry "Would verify stock LightDM config (${ldm_conf}) uses /etc/lightdm/Xsession & lightdm-gtk-greeter"
        return 0
    fi

    if [[ ! -f "${ldm_conf}" ]]; then
        info "${ldm_conf} not present yet (will be provided by lightdm package)."
        return 0
    fi

    # Audited system uses stock LightDM defaults:
    #   [LightDM] run-directory=/run/lightdm
    #   [Seat:*]  session-wrapper=/etc/lightdm/Xsession
    #   greeter:  lightdm-gtk-greeter (stock defaults)
    if ! grep -Eq '^[[:space:]]*session-wrapper=/etc/lightdm/Xsession' "${ldm_conf}"; then
        run_root sed -i 's|^#session-wrapper=.*|session-wrapper=/etc/lightdm/Xsession|' "${ldm_conf}"
    fi
    ok "LightDM configuration verified (stock defaults + Xsession wrapper)"
}

configure_user_groups() {
    section "Ensuring User Groups (${TARGET_USER}: ${USER_GROUPS[*]})"
    local grp
    for grp in "${USER_GROUPS[@]}"; do
        if getent group "${grp}" >/dev/null 2>&1; then
            if id -nG "${TARGET_USER}" 2>/dev/null | tr ' ' '\n' | grep -Fxq "${grp}"; then
                ok "User ${TARGET_USER} already in group '${grp}'"
            else
                run_root usermod -aG "${grp}" "${TARGET_USER}"
                ok "Added ${TARGET_USER} to group '${grp}'"
            fi
        else
            warn "Group '${grp}' does not exist; skipping."
        fi
    done
}

# -----------------------------------------------------------------------------
# Phase 2: Packages & Fonts
# -----------------------------------------------------------------------------
install_official_packages() {
    section "Installing Official Pacman Packages"

    local -a all_pkgs=(
        "${PKGS_KERNEL_BOOT[@]}"
        "${PKGS_SYSTEM[@]}"
        "${PKGS_XORG_GPU[@]}"
        "${PKGS_AUDIO_NET[@]}"
        "${PKGS_DESKTOP[@]}"
        "${PKGS_IME[@]}"
        "${PKGS_FONTS[@]}"
        "${PKGS_APPS[@]}"
    )

    info "Package groups:"
    info "  Kernel/Boot (${#PKGS_KERNEL_BOOT[@]}): ${PKGS_KERNEL_BOOT[*]}"
    info "  System/CLI  (${#PKGS_SYSTEM[@]}): ${PKGS_SYSTEM[*]}"
    info "  Xorg/GPU    (${#PKGS_XORG_GPU[@]}): ${PKGS_XORG_GPU[*]}"
    info "  Audio/Net   (${#PKGS_AUDIO_NET[@]}): ${PKGS_AUDIO_NET[*]}"
    info "  Desktop     (${#PKGS_DESKTOP[@]}): ${PKGS_DESKTOP[*]}"
    info "  IME/Fcitx5  (${#PKGS_IME[@]}): ${PKGS_IME[*]}"
    info "  Fonts       (${#PKGS_FONTS[@]}): ${PKGS_FONTS[*]}"
    info "  Apps        (${#PKGS_APPS[@]}): ${PKGS_APPS[*]}"
    info "  Total official packages: ${#all_pkgs[@]}"

    if (( DRY_RUN == 1 )); then
        dry "Would run: pacman -Syu --needed --noconfirm (${#all_pkgs[@]} packages)"
        return 0
    fi

    if ! command -v pacman >/dev/null 2>&1; then
        err "pacman not found — this script targets Arch Linux."
        exit 1
    fi

    run_root pacman -Syu --needed --noconfirm "${all_pkgs[@]}"
    ok "Official pacman packages installed/verified (${#all_pkgs[@]} packages)"
}

install_aur_packages() {
    section "Optional AUR Packages"

    if (( ${#PKGS_AUR[@]} == 0 )); then
        info "No AUR packages configured (audited system has 0 foreign packages); skipping."
        return 0
    fi

    local helper=""
    if command -v paru >/dev/null 2>&1; then
        helper="paru"
    elif command -v yay >/dev/null 2>&1; then
        helper="yay"
    fi

    if [[ -z "${helper}" ]]; then
        warn "Neither 'paru' nor 'yay' is installed; skipping ${#PKGS_AUR[@]} AUR package(s): ${PKGS_AUR[*]}"
        return 0
    fi

    if (( DRY_RUN == 1 )); then
        dry "Would run: ${helper} -S --needed --noconfirm ${PKGS_AUR[*]}"
        return 0
    fi

    "${helper}" -S --needed --noconfirm "${PKGS_AUR[@]}"
    ok "AUR packages installed via ${helper}"
}

ensure_nerd_font() {
    section "Ensuring JetBrainsMono Nerd Font"

    # Preferred path: official [extra] package `ttf-jetbrains-mono-nerd`
    if command -v pacman >/dev/null 2>&1 && pacman -Qq ttf-jetbrains-mono-nerd >/dev/null 2>&1; then
        ok "ttf-jetbrains-mono-nerd is installed via pacman"
        if (( DRY_RUN == 0 )) && command -v fc-cache >/dev/null 2>&1; then
            fc-cache -f >/dev/null 2>&1 || true
        fi
        return 0
    fi

    local font_dir="${TARGET_HOME}/.local/share/fonts/JetBrainsMonoNerdFont"
    if [[ -d "${font_dir}" ]] && find "${font_dir}" -maxdepth 1 -name '*.ttf' -print -quit 2>/dev/null | grep -q .; then
        ok "JetBrainsMono Nerd Font already present in ${font_dir}"
        return 0
    fi

    local url="https://github.com/ryanoasis/nerd-fonts/releases/download/${NERD_FONT_FALLBACK_VER}/JetBrainsMono.tar.xz"
    if (( DRY_RUN == 1 )); then
        dry "Fallback if ttf-jetbrains-mono-nerd unavailable: download ${url} -> ${font_dir} && fc-cache -fv"
        return 0
    fi

    if ! command -v curl >/dev/null 2>&1; then
        warn "curl not available for JetBrainsMono Nerd Font tarball fallback; install ttf-jetbrains-mono-nerd via pacman."
        return 0
    fi

    info "Installing fallback JetBrainsMono Nerd Font tarball (${NERD_FONT_FALLBACK_VER}) into ${font_dir}..."
    local tmp_tar
    tmp_tar="$(mktemp /tmp/jetbrains-nf.XXXXXX.tar.xz)"
    if curl -fsSL "${url}" -o "${tmp_tar}"; then
        mkdir -p "${font_dir}"
        tar -xJf "${tmp_tar}" -C "${font_dir}"
        rm -f "${tmp_tar}"
        if command -v fc-cache >/dev/null 2>&1; then
            fc-cache -fv "${font_dir}" >/dev/null 2>&1 || true
        fi
        ok "Installed JetBrainsMono Nerd Font into ${font_dir}"
    else
        rm -f "${tmp_tar}"
        warn "Could not download JetBrainsMono Nerd Font fallback; install ttf-jetbrains-mono-nerd via pacman."
    fi
}

# -----------------------------------------------------------------------------
# Phase 3: System & User Systemd Services
# -----------------------------------------------------------------------------
enable_system_services() {
    section "Enabling System Systemd Services"
    local svc
    for svc in "${SYSTEM_SERVICES[@]}"; do
        if (( DRY_RUN == 1 )); then
            dry "Would run: systemctl enable ${svc}"
            continue
        fi
        if systemctl list-unit-files "${svc}" >/dev/null 2>&1; then
            run_root systemctl enable "${svc}" >/dev/null
            ok "Enabled system unit: ${svc}"
        else
            warn "System unit not found (package not installed?): ${svc}"
        fi
    done
}

enable_user_services() {
    section "Enabling User Systemd Services"
    local svc
    for svc in "${USER_SERVICES[@]}"; do
        if (( DRY_RUN == 1 )); then
            dry "Would run: systemctl --user enable ${svc}"
            continue
        fi
        if systemctl --user list-unit-files "${svc}" >/dev/null 2>&1; then
            systemctl --user enable "${svc}" >/dev/null 2>&1 || warn "Could not enable user unit ${svc} (no active user bus)"
            ok "Enabled user unit: ${svc}"
        else
            info "User unit not present (skipping): ${svc}"
        fi
    done
}

# -----------------------------------------------------------------------------
# Phase 4: Standalone External Monitor Hotplug Daemon & Config
# -----------------------------------------------------------------------------
install_monitor_hotplug() {
    section "Installing Standalone External Monitor Hotplug Daemon"

    write_user_file "${TARGET_HOME}/.config/monitor-hotplug.conf" 0644 <<'EOF'
# Standalone external monitor hotplug configuration
# Used by ~/.local/bin/monitor-hotplug.sh

# Layout mode when an external monitor is connected: extend | mirror
MODE=extend

# External monitor placement relative to primary (used when MODE=extend):
# right-of | left-of | above | below
POS=right-of

# Preferred primary display: auto (prefers internal eDP*/LVDS*) or output name (e.g. eDP-1)
PRIMARY_PREF=auto

# Auto-enable external monitor on plug-in: on | off
# (Unplugged outputs are always turned --off and black screens rescued even if off)
HOTPLUG=on

# Optional per-output resolution overrides (replace '-' with '_' in output names):
# RES_eDP_1=auto
# RES_HDMI_1=1920x1080
EOF

    write_user_file "${TARGET_HOME}/.local/bin/monitor-hotplug.sh" 0755 <<'__MONITOR_HOTPLUG_EOF__'
#!/usr/bin/env bash
# =============================================================================
# monitor-hotplug.sh — 100% Standalone External Monitor Hotplug Daemon (X11/i3)
# =============================================================================
# Features:
#   - Zero dependency on Polybar or any external menu/library scripts
#   - Single-instance daemon via `flock -n` on /tmp/monitor-hotplug.lock
#   - Event-driven via `udevadm monitor --udev --subsystem-match=drm`
#     with ~0.8s burst debounce, 30s heartbeat, and 3s fallback polling
#   - Uses `xrandr --current` (no periodic EDID reprobe spam / screen flicker)
#   - Auto-enables newly connected external outputs (HDMI*/DP*/VGA*/DVI*) in
#     extend or mirror mode while keeping internal panel (eDP*/LVDS*) --primary
#   - Immediately turns --off disconnected active outputs on unplug and always
#     guarantees primary stays --auto --primary (never black-screens!)
#   - Re-applies ~/.fehbg if executable (and optionally reloads
#     ~/.config/polybar/launch.sh ONLY if present and executable)
#
# Usage:
#   monitor-hotplug.sh          Run as background/foreground single-instance daemon
#   monitor-hotplug.sh --sync   Perform a one-shot monitor layout reconcile
#   monitor-hotplug.sh --help   Show usage
# =============================================================================

set -u

export DISPLAY="${DISPLAY:-:0}"

CONFIG_FILE="${XDG_CONFIG_HOME:-${HOME}/.config}/monitor-hotplug.conf"
DAEMON_LOCK="/tmp/monitor-hotplug.lock"
APPLY_LOCK="/tmp/monitor-hotplug-apply.lock"
LOG_FILE="/tmp/monitor-hotplug.log"
DEBOUNCE_SEC="0.8"
HEARTBEAT_SEC="30"
FALLBACK_POLL_SEC="3"

# Runtime configuration defaults
MODE="extend"
POS="right-of"
PRIMARY_PREF="auto"
HOTPLUG="on"
declare -A RES_MAP=()

# Cached xrandr state
XRANDR_CACHE=""
PRIMARY_OUT=""
SECONDARY_OUT=""
declare -a EXTRA_OUTS=()
LIVE_CONNECTED_COUNT=0
LIVE_ACTIVE_COUNT=0

# Daemon state
ACTIVE_UDEV_PID=""
ACTIVE_FIFO=""
PREV_CONNECTED=""
INITIALIZED=0
XRANDR_FAIL_COUNT=0

log() {
    printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "${LOG_FILE}" 2>/dev/null || true
}

sanitize_output_name() {
    printf '%s' "${1//[^A-Za-z0-9_]/_}"
}

load_config() {
    MODE="extend"
    POS="right-of"
    PRIMARY_PREF="auto"
    HOTPLUG="on"
    RES_MAP=()

    [[ -f "${CONFIG_FILE}" ]] || return 0

    local line key val out_key
    while IFS= read -r line || [[ -n "${line}" ]]; do
        line="${line%$'\r'}"
        [[ -z "${line}" || "${line}" == \#* ]] && continue
        [[ "${line}" == *=* ]] || continue
        key="${line%%=*}"
        val="${line#*=}"
        val="${val#\"}"
        val="${val%\"}"
        val="${val#\'}"
        val="${val%\'}"

        case "${key}" in
            MODE)
                case "${val}" in
                    extend|mirror|primary|secondary) MODE="${val}" ;;
                esac
                ;;
            POS)
                case "${val}" in
                    right-of|left-of|above|below) POS="${val}" ;;
                esac
                ;;
            PRIMARY_PREF)
                [[ -n "${val}" ]] && PRIMARY_PREF="${val}"
                ;;
            HOTPLUG)
                case "${val}" in
                    on|off) HOTPLUG="${val}" ;;
                esac
                ;;
            RES_*)
                out_key="${key#RES_}"
                if [[ -n "${out_key}" && ( "${val}" == "auto" || "${val}" =~ ^[0-9]+x[0-9]+$ ) ]]; then
                    RES_MAP["${out_key}"]="${val}"
                fi
                ;;
        esac
    done < "${CONFIG_FILE}"
}

get_saved_res() {
    local key
    key="$(sanitize_output_name "$1")"
    printf '%s' "${RES_MAP[${key}]:-auto}"
}

refresh_xrandr_cache() {
    if ! command -v xrandr >/dev/null 2>&1; then
        XRANDR_CACHE=""
        return 1
    fi
    XRANDR_CACHE="$(xrandr --current 2>/dev/null 7>&- 8>&- 9>&-)" || {
        XRANDR_CACHE=""
        return 1
    }
    [[ -n "${XRANDR_CACHE}" ]]
}

get_connected_outputs() {
    awk '$2 == "connected" { print $1 }' <<< "${XRANDR_CACHE}"
}

get_connected_active_outputs() {
    awk '
        $2 == "connected" {
            for (i = 3; i <= NF; i++) {
                if ($i ~ /^[0-9]+x[0-9]+\+[0-9]+\+[0-9]+$/) {
                    print $1
                    break
                }
            }
        }
    ' <<< "${XRANDR_CACHE}"
}

get_disconnected_active_outputs() {
    awk '
        $2 == "disconnected" {
            for (i = 3; i <= NF; i++) {
                if ($i ~ /^[0-9]+x[0-9]+\+[0-9]+\+[0-9]+$/) {
                    print $1
                    break
                }
            }
        }
    ' <<< "${XRANDR_CACHE}"
}

get_xrandr_primary() {
    awk '$2 == "connected" && $3 == "primary" { print $1; exit }' <<< "${XRANDR_CACHE}"
}

is_output_active() {
    local target="$1"
    awk -v target="${target}" '
        $1 == target {
            for (i = 3; i <= NF; i++) {
                if ($i ~ /^[0-9]+x[0-9]+\+[0-9]+\+[0-9]+$/) {
                    found = 1
                    exit
                }
            }
        }
        END { exit(found ? 0 : 1) }
    ' <<< "${XRANDR_CACHE}"
}

list_output_modes() {
    local target="$1"
    awk -v target="${target}" '
        $1 == target && $2 == "connected" { in_sec = 1; next }
        in_sec && /^[^[:space:]]/ { in_sec = 0 }
        in_sec && /^[[:space:]]+[0-9]+x[0-9]+([[:space:]]|$)/ {
            mode = $1
            if (mode ~ /^[0-9]+x[0-9]+$/ && !(mode in seen)) {
                seen[mode] = 1
                split(mode, wh, "x")
                area = wh[1] * wh[2]
                printf "%012d %06d %s\n", area, wh[1], mode
            }
        }
    ' <<< "${XRANDR_CACHE}" | LC_ALL=C sort -rn | awk '{ print $3 }'
}

output_supports_resolution() {
    local out="$1"
    local res="$2"
    [[ -n "${res}" && "${res}" != "auto" ]] || return 1
    list_output_modes "${out}" | grep -Fxq "${res}"
}

find_best_common_resolution() {
    local out1="$1"
    local out2="$2"
    local r1 r2 m

    r1="$(get_saved_res "${out1}")"
    if [[ "${r1}" != "auto" ]] && output_supports_resolution "${out1}" "${r1}" && output_supports_resolution "${out2}" "${r1}"; then
        printf '%s' "${r1}"
        return 0
    fi

    r2="$(get_saved_res "${out2}")"
    if [[ "${r2}" != "auto" ]] && output_supports_resolution "${out1}" "${r2}" && output_supports_resolution "${out2}" "${r2}"; then
        printf '%s' "${r2}"
        return 0
    fi

    while IFS= read -r m; do
        [[ -z "${m}" ]] && continue
        if output_supports_resolution "${out2}" "${m}"; then
            printf '%s' "${m}"
            return 0
        fi
    done < <(list_output_modes "${out1}")

    return 1
}

detect_monitors() {
    PRIMARY_OUT=""
    SECONDARY_OUT=""
    EXTRA_OUTS=()
    LIVE_CONNECTED_COUNT=0
    LIVE_ACTIVE_COUNT=0

    local -a connected=()
    local -a active=()
    local out xr_primary

    while IFS= read -r out; do
        [[ -n "${out}" ]] && connected+=("${out}")
    done < <(get_connected_outputs)

    while IFS= read -r out; do
        [[ -n "${out}" ]] && active+=("${out}")
    done < <(get_connected_active_outputs)

    LIVE_CONNECTED_COUNT="${#connected[@]}"
    LIVE_ACTIVE_COUNT="${#active[@]}"
    (( LIVE_CONNECTED_COUNT == 0 )) && return 1

    # 1. Preferred primary from config (if connected)
    if [[ "${PRIMARY_PREF}" != "auto" ]]; then
        for out in "${connected[@]}"; do
            if [[ "${out}" == "${PRIMARY_PREF}" ]]; then
                PRIMARY_OUT="${out}"
                break
            fi
        done
    fi

    # 2. Internal laptop panel (eDP* / LVDS*)
    if [[ -z "${PRIMARY_OUT}" ]]; then
        for out in "${connected[@]}"; do
            if [[ "${out}" == eDP* || "${out}" == LVDS* ]]; then
                PRIMARY_OUT="${out}"
                break
            fi
        done
    fi

    # 3. Current xrandr primary
    if [[ -z "${PRIMARY_OUT}" ]]; then
        xr_primary="$(get_xrandr_primary)"
        for out in "${connected[@]}"; do
            if [[ "${out}" == "${xr_primary}" ]]; then
                PRIMARY_OUT="${out}"
                break
            fi
        done
    fi

    # 4. First connected output
    if [[ -z "${PRIMARY_OUT}" ]]; then
        PRIMARY_OUT="${connected[0]}"
    fi

    # Secondary: prefer external display (HDMI*/DP*/VGA*/DVI* or any non-internal)
    for out in "${connected[@]}"; do
        [[ "${out}" == "${PRIMARY_OUT}" ]] && continue
        if [[ "${out}" == HDMI* || "${out}" == DP* || "${out}" == DisplayPort* || "${out}" == VGA* || "${out}" == DVI* ]]; then
            SECONDARY_OUT="${out}"
            break
        fi
    done
    if [[ -z "${SECONDARY_OUT}" ]]; then
        for out in "${connected[@]}"; do
            [[ "${out}" == "${PRIMARY_OUT}" ]] && continue
            if [[ "${out}" != eDP* && "${out}" != LVDS* ]]; then
                SECONDARY_OUT="${out}"
                break
            fi
        done
    fi
    if [[ -z "${SECONDARY_OUT}" ]]; then
        for out in "${connected[@]}"; do
            [[ "${out}" == "${PRIMARY_OUT}" ]] && continue
            SECONDARY_OUT="${out}"
            break
        done
    fi

    # Any 3rd+ connected outputs
    for out in "${connected[@]}"; do
        [[ "${out}" == "${PRIMARY_OUT}" || "${out}" == "${SECONDARY_OUT}" ]] && continue
        EXTRA_OUTS+=("${out}")
    done

    return 0
}

post_apply_hooks() {
    # Re-apply wallpaper if ~/.fehbg exists and is executable
    if [[ -x "${HOME}/.fehbg" ]]; then
        "${HOME}/.fehbg" </dev/null >/dev/null 2>&1 7>&- 8>&- 9>&- || true
    fi

    # Reload Polybar ONLY if the user has separately installed ~/.config/polybar/launch.sh
    if [[ -x "${HOME}/.config/polybar/launch.sh" ]]; then
        if command -v setsid >/dev/null 2>&1; then
            setsid -f "${HOME}/.config/polybar/launch.sh" </dev/null >/dev/null 2>&1 7>&- 8>&- 9>&- || true
        else
            nohup "${HOME}/.config/polybar/launch.sh" </dev/null >/dev/null 2>&1 7>&- 8>&- 9>&- &
            disown 2>/dev/null || true
        fi
    fi
}

_resolve_mode_args() {
    local out="$1"
    local force_auto="${2:-0}"
    local saved_res

    if [[ "${force_auto}" == "1" ]]; then
        _MODE_ARGS=(--auto)
        return 0
    fi

    saved_res="$(get_saved_res "${out}")"
    if [[ "${saved_res}" != "auto" ]] && output_supports_resolution "${out}" "${saved_res}"; then
        _MODE_ARGS=(--mode "${saved_res}")
    else
        _MODE_ARGS=(--auto)
    fi
}

_run_xrandr_layout() {
    local effective_mode="$1"
    local force_auto="${2:-0}"
    local -a args=()
    local -a _MODE_ARGS=()
    local disc extra common_res pos_flag

    # Always disable any disconnected outputs that still hold an active CRTC
    while IFS= read -r disc; do
        [[ -n "${disc}" ]] && args+=(--output "${disc}" --off)
    done < <(get_disconnected_active_outputs)

    case "${effective_mode}" in
        primary)
            _resolve_mode_args "${PRIMARY_OUT}" "${force_auto}"
            args+=(--output "${PRIMARY_OUT}" "${_MODE_ARGS[@]}" --primary)
            [[ -n "${SECONDARY_OUT}" ]] && args+=(--output "${SECONDARY_OUT}" --off)
            for extra in "${EXTRA_OUTS[@]}"; do
                args+=(--output "${extra}" --off)
            done
            ;;
        extend)
            case "${POS}" in
                right-of|left-of|above|below) pos_flag="--${POS}" ;;
                *) pos_flag="--right-of" ;;
            esac
            _resolve_mode_args "${PRIMARY_OUT}" "${force_auto}"
            args+=(--output "${PRIMARY_OUT}" "${_MODE_ARGS[@]}" --primary)
            _resolve_mode_args "${SECONDARY_OUT}" "${force_auto}"
            args+=(--output "${SECONDARY_OUT}" "${_MODE_ARGS[@]}" "${pos_flag}" "${PRIMARY_OUT}")
            for extra in "${EXTRA_OUTS[@]}"; do
                args+=(--output "${extra}" --off)
            done
            ;;
        mirror)
            common_res=""
            if [[ "${force_auto}" != "1" ]]; then
                common_res="$(find_best_common_resolution "${PRIMARY_OUT}" "${SECONDARY_OUT}" || true)"
            fi
            if [[ -n "${common_res}" ]]; then
                args+=(--output "${PRIMARY_OUT}" --mode "${common_res}" --primary)
                args+=(--output "${SECONDARY_OUT}" --mode "${common_res}" --same-as "${PRIMARY_OUT}")
            else
                args+=(--output "${PRIMARY_OUT}" --auto --primary)
                args+=(--output "${SECONDARY_OUT}" --auto --same-as "${PRIMARY_OUT}")
            fi
            for extra in "${EXTRA_OUTS[@]}"; do
                args+=(--output "${extra}" --off)
            done
            ;;
        *)
            return 1
            ;;
    esac

    xrandr "${args[@]}" >/dev/null 2>&1 7>&- 8>&- 9>&-
}

apply_layout() {
    local requested_mode="$1"
    local effective_mode="${requested_mode}"

    # Safety: never disable primary when no secondary display is connected
    if [[ -z "${SECONDARY_OUT}" ]]; then
        effective_mode="primary"
    fi

    if ! _run_xrandr_layout "${effective_mode}" 0; then
        # Retry requested mode with --auto
        if ! _run_xrandr_layout "${effective_mode}" 1; then
            # Ultimate safety rescue: keep primary active so screen never goes black
            _run_xrandr_layout "primary" 1 || return 1
        fi
    fi

    post_apply_hooks
    return 0
}

sync_monitors() {
    (
        flock -w 5 7 || exit 0

        load_config
        refresh_xrandr_cache || exit 1
        detect_monitors || true

        local -a disc_outs=()
        local disc connected_set active_set dual_mode
        while IFS= read -r disc; do
            [[ -n "${disc}" ]] && disc_outs+=("${disc}")
        done < <(get_disconnected_active_outputs)

        # HOTPLUG=off: still turn off disconnected outputs and rescue black screens
        if [[ "${HOTPLUG}" == "off" ]]; then
            local -a off_args=()
            local changed=0
            for disc in "${disc_outs[@]}"; do
                off_args+=(--output "${disc}" --off)
            done
            if (( LIVE_ACTIVE_COUNT == 0 )) && [[ -n "${PRIMARY_OUT}" ]]; then
                off_args+=(--output "${PRIMARY_OUT}" --auto --primary)
                xrandr "${off_args[@]}" >/dev/null 2>&1 7>&- 8>&- 9>&- || true
                changed=1
            elif (( ${#off_args[@]} > 0 )); then
                xrandr "${off_args[@]}" >/dev/null 2>&1 7>&- 8>&- 9>&- || true
                changed=1
            fi
            (( changed == 1 )) && post_apply_hooks
            exit 0
        fi

        # Edge case: zero connected displays reported
        if (( LIVE_CONNECTED_COUNT == 0 )); then
            if (( ${#disc_outs[@]} > 0 )); then
                local -a off_args=()
                for disc in "${disc_outs[@]}"; do
                    off_args+=(--output "${disc}" --off)
                done
                xrandr "${off_args[@]}" >/dev/null 2>&1 7>&- 8>&- 9>&- || true
            fi
            exit 0
        fi

        # No-op guard: if all connected outputs are already active and no
        # disconnected outputs hold stale geometries, do nothing (zero flicker).
        connected_set="$(get_connected_outputs | LC_ALL=C sort | paste -sd ',' -)"
        active_set="$(get_connected_active_outputs | LC_ALL=C sort | paste -sd ',' -)"
        if (( ${#disc_outs[@]} == 0 )) && [[ -n "${connected_set}" && "${connected_set}" == "${active_set}" ]]; then
            exit 0
        fi

        # Single monitor (or secondary unplugged): keep primary active & disable disconnected
        if [[ -z "${SECONDARY_OUT}" ]]; then
            log "Reconciling single display: primary=${PRIMARY_OUT} (disconnected active: ${#disc_outs[@]})"
            apply_layout "primary"
            exit $?
        fi

        # Dual monitor: enable newly connected secondary or rescue 0-active state
        if ! is_output_active "${SECONDARY_OUT}" || (( LIVE_ACTIVE_COUNT == 0 )); then
            dual_mode="extend"
            [[ "${MODE}" == "mirror" ]] && dual_mode="mirror"
            log "Reconciling dual display: primary=${PRIMARY_OUT}, secondary=${SECONDARY_OUT}, mode=${dual_mode}, pos=${POS}"
            apply_layout "${dual_mode}"
            exit $?
        fi

        # Both displays already active; clean up any stale disconnected outputs
        if (( ${#disc_outs[@]} > 0 )); then
            local -a off_args=()
            for disc in "${disc_outs[@]}"; do
                off_args+=(--output "${disc}" --off)
            done
            xrandr "${off_args[@]}" >/dev/null 2>&1 7>&- 8>&- 9>&- || true
            post_apply_hooks
        fi
        exit 0
    ) 7>"${APPLY_LOCK}"
}

# -----------------------------------------------------------------------------
# Daemon Loop (Single-Instance DRM Watcher + Lightweight Fallback Poll)
# -----------------------------------------------------------------------------
cleanup_daemon() {
    if [[ -n "${ACTIVE_UDEV_PID}" ]]; then
        kill "${ACTIVE_UDEV_PID}" 2>/dev/null || true
        wait "${ACTIVE_UDEV_PID}" 2>/dev/null || true
        ACTIVE_UDEV_PID=""
    fi
    if [[ -n "${ACTIVE_FIFO}" && -p "${ACTIVE_FIFO}" ]]; then
        rm -f "${ACTIVE_FIFO}"
        ACTIVE_FIFO=""
    fi
}

on_signal() {
    cleanup_daemon
    exit 0
}

get_connected_snapshot() {
    local query
    query="$(xrandr --current 2>/dev/null 8>&- 9>&-)" || return 1
    printf '%s\n' "${query}" | awk '$2 == "connected" { print $1 }' | LC_ALL=C sort | paste -sd ',' -
}

handle_check() {
    local reason="$1"
    local current rc

    if ! current="$(get_connected_snapshot)"; then
        XRANDR_FAIL_COUNT=$((XRANDR_FAIL_COUNT + 1))
        log "xrandr --current failed (reason=${reason}, count=${XRANDR_FAIL_COUNT})"
        if (( XRANDR_FAIL_COUNT >= 5 )); then
            log "X display ${DISPLAY} unavailable; exiting monitor-hotplug daemon"
            exit 0
        fi
        return 1
    fi

    XRANDR_FAIL_COUNT=0

    if (( INITIALIZED == 0 )); then
        PREV_CONNECTED="${current}"
        INITIALIZED=1
        log "Initialized connected outputs baseline (${reason}): [${PREV_CONNECTED:-none}]"
        return 0
    fi

    if [[ "${current}" != "${PREV_CONNECTED}" ]]; then
        log "Connected outputs changed (${reason}): [${PREV_CONNECTED:-none}] -> [${current:-none}]"
        PREV_CONNECTED="${current}"
        if sync_monitors; then
            log "Hotplug sync succeeded"
        else
            rc=$?
            log "Hotplug sync exited with code ${rc}"
        fi
    fi

    return 0
}

run_udev_loop() {
    local fifo udev_pid line rc drain_count
    fifo="$(mktemp -u /tmp/monitor-hotplug.XXXXXX.fifo)"
    mkfifo "${fifo}" || return 1
    ACTIVE_FIFO="${fifo}"

    if command -v stdbuf >/dev/null 2>&1; then
        stdbuf -oL udevadm monitor --udev --subsystem-match=drm </dev/null >"${fifo}" 2>/dev/null 9>&- &
    else
        udevadm monitor --udev --subsystem-match=drm </dev/null >"${fifo}" 2>/dev/null 9>&- &
    fi
    udev_pid=$!
    ACTIVE_UDEV_PID="${udev_pid}"

    exec 8<"${fifo}"
    rm -f "${fifo}"
    ACTIVE_FIFO=""

    log "Monitoring DRM hotplug events via udevadm (pid=${udev_pid})"

    while true; do
        if IFS= read -r -t "${HEARTBEAT_SEC}" -u 8 line; then
            if [[ "${line}" =~ ^UDEV[[:space:]]+\[ ]]; then
                # Debounce rapid kernel DRM event bursts (~0.8s settle window)
                drain_count=0
                while (( drain_count < 6 )); do
                    if IFS= read -r -t "${DEBOUNCE_SEC}" -u 8 _; then
                        drain_count=$((drain_count + 1))
                    else
                        rc=$?
                        if (( rc <= 128 )); then
                            exec 8<&-
                            kill "${udev_pid}" 2>/dev/null || true
                            wait "${udev_pid}" 2>/dev/null || true
                            ACTIVE_UDEV_PID=""
                            handle_check "udev-drm" || true
                            return 1
                        fi
                        break
                    fi
                done
                handle_check "udev-drm" || true
            fi
        else
            rc=$?
            if (( rc > 128 )); then
                if ! kill -0 "${udev_pid}" 2>/dev/null; then
                    break
                fi
                handle_check "heartbeat" || true
            else
                break
            fi
        fi
    done

    exec 8<&-
    kill "${udev_pid}" 2>/dev/null || true
    wait "${udev_pid}" 2>/dev/null || true
    ACTIVE_UDEV_PID=""
    log "udevadm monitor exited; switching to fallback polling"
    return 1
}

run_fallback_poll() {
    local polls=0
    log "Running lightweight fallback poll every ${FALLBACK_POLL_SEC}s"
    while true; do
        sleep "${FALLBACK_POLL_SEC}" 9>&- &
        wait $! 2>/dev/null || true
        handle_check "fallback-poll" || true
        polls=$((polls + 1))
        if (( polls >= 20 )) && command -v udevadm >/dev/null 2>&1; then
            return 0
        fi
    done
}

run_daemon() {
    # Enforce single instance so i3 restarts never spawn duplicate daemons
    exec 9>>"${DAEMON_LOCK}"
    if ! flock -n 9; then
        exit 0
    fi
    printf '%s\n' "$$" > "${DAEMON_LOCK}"

    trap cleanup_daemon EXIT
    trap on_signal INT TERM

    # Capture initial connected outputs snapshot (brief retry while X initializes)
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        if PREV_CONNECTED="$(get_connected_snapshot)"; then
            INITIALIZED=1
            break
        fi
        sleep 0.5 9>&-
    done

    log "monitor-hotplug daemon started (pid=$$, DISPLAY=${DISPLAY}, connected=[${PREV_CONNECTED:-none}])"

    # Reconcile initial state on login (no-op if displays already match)
    if (( INITIALIZED == 1 )); then
        sync_monitors || true
    fi

    while true; do
        if command -v udevadm >/dev/null 2>&1; then
            run_udev_loop || true
        fi
        run_fallback_poll
    done
}

show_help() {
    cat <<'EOF'
Usage: monitor-hotplug.sh [--sync | --help]

Standalone external monitor hotplug daemon for X11/i3.
  (no args)   Run single-instance DRM hotplug watcher daemon
  --sync      Perform an immediate one-shot monitor layout reconcile
  --help      Show this help message

Configuration file: ~/.config/monitor-hotplug.conf
EOF
}

case "${1:-}" in
    --sync)
        sync_monitors
        ;;
    -h|--help)
        show_help
        ;;
    "")
        run_daemon
        ;;
    *)
        printf 'Unknown option: %s\n' "$1" >&2
        show_help >&2
        exit 2
        ;;
esac
__MONITOR_HOTPLUG_EOF__
}

# -----------------------------------------------------------------------------
# Final Summary
# -----------------------------------------------------------------------------
print_summary() {
    section "Setup Summary"
    if (( DRY_RUN == 1 )); then
        info "Mode: DRY-RUN (no files, packages, or services were modified)"
    elif (( ONLY_HOTPLUG == 1 )); then
        info "Mode: ONLY-HOTPLUG (target HOME: ${TARGET_HOME})"
    else
        info "Mode: FULL SETUP (target user: ${TARGET_USER}, HOME: ${TARGET_HOME})"
    fi

    if (( DRY_RUN == 0 )); then
        ok "Hotplug files written:    ${FILES_WRITTEN}"
        ok "Hotplug files unchanged:  ${FILES_UNCHANGED}"
        ok "Existing files backed up: ${FILES_BACKED_UP}"
    fi

    printf '\n%sNext steps:%s\n' "${C_BOLD}" "${C_RESET}"
    printf '  1. Start monitor hotplug in your WM config: exec --no-startup-id $HOME/.local/bin/monitor-hotplug.sh\n'
    printf '  2. Customize %s/.config/monitor-hotplug.conf (manual reconcile: %s/.local/bin/monitor-hotplug.sh --sync)\n' "${TARGET_HOME}" "${TARGET_HOME}"
    printf '  3. If bringing your own dotfiles, set Fcitx5 env vars (~/.xprofile or ~/.config/environment.d/):\n'
    printf '     GTK_IM_MODULE=fcitx QT_IM_MODULE=fcitx XMODIFIERS=@im=fcitx SDL_IM_MODULE=fcitx GLFW_IM_MODULE=ibus\n'
}

# -----------------------------------------------------------------------------
# Main Entrypoint
# -----------------------------------------------------------------------------
main() {
    parse_args "$@"

    printf '%s%sArch Linux Automated Setup — System, Packages, Services & Monitor Hotplug%s\n' \
        "${C_BOLD}" "${C_GOLD}" "${C_RESET}"
    info "Target user: ${TARGET_USER} | Target HOME: ${TARGET_HOME}"

    ensure_sudo

    if (( SKIP_SYSTEM == 0 )); then
        configure_pacman
        configure_locale_time_host
        configure_user_groups
    else
        info "Skipping system configuration (--skip-system / --only-hotplug)"
    fi

    if (( SKIP_PACKAGES == 0 )); then
        install_official_packages
        install_aur_packages
        ensure_nerd_font
    else
        info "Skipping package installation (--skip-packages / --only-hotplug)"
    fi

    if (( SKIP_SYSTEM == 0 )); then
        configure_lightdm
    fi

    if (( SKIP_SERVICES == 0 )); then
        enable_system_services
        enable_user_services
    else
        info "Skipping systemd service enablement (--skip-services / --only-hotplug)"
    fi

    install_monitor_hotplug

    print_summary
}

main "$@"
