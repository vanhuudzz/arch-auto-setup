# arch-auto-setup

Idempotent Arch Linux provisioning script for system tuning, categorized official packages, systemd services, JetBrainsMono Nerd Font, and a standalone X11/i3 external monitor hotplug daemon.

## What It Installs

1. **System Configuration & Tuning**
   - `/etc/pacman.conf`: enables `CheckSpace` and sets `ParallelDownloads = 5` (with timestamped backup).
   - Timezone (`Asia/Ho_Chi_Minh`), locale (`en_US.UTF-8`), console keymap (stock Arch default US), and hostname (only if `/etc/hostname` is missing or empty).
   - User groups: `wheel`, `audio`, `video`.
   - LightDM check: verifies stock defaults and `session-wrapper=/etc/lightdm/Xsession`.
2. **Categorized Official Packages (`pacman`) + Optional AUR Hook**
   - **Kernel & Boot**: `base`, `linux`, `linux-headers`, `linux-firmware`, `linux-firmware-intel`, `intel-ucode`, `grub`, `efibootmgr`
   - **System & CLI**: `base-devel`, `sudo`, `git`, `curl`, `wget`, `vim`, `nano`, `htop`, `btop`, `reflector`, `xdg-utils`, `acpi`, `acpid`, `tlp`, `upower`
   - **Xorg & Intel GPU**: `xorg-server`, `xorg-xinit`, `xorg-xrandr`, `xorg-xsetroot`, `mesa`, `vulkan-intel`, `intel-media-driver`
   - **Audio & Networking**: `pulseaudio`, `alsa-utils`, `pavucontrol`, `bluez`, `bluez-utils`, `networkmanager`, `iwd`
   - **Desktop / WM**: `i3-wm`, `picom`, `rofi`, `dmenu`, `feh`, `lightdm`, `lightdm-gtk-greeter`, `polybar`
   - **Input Method (Fcitx5)**: `fcitx5`, `fcitx5-bamboo`, `fcitx5-unikey`, `fcitx5-configtool`, `fcitx5-gtk`, `fcitx5-qt`
   - **Fonts**: `ttf-jetbrains-mono-nerd` (with GitHub Nerd Fonts tarball fallback if unavailable)
   - **Apps**: `alacritty`, `firefox`, `code`
   - Optional `PKGS_AUR=()` array in the script automatically uses `paru` or `yay` when populated.
3. **Systemd Services**
   - **System**: `lightdm.service`, `NetworkManager.service`, `NetworkManager-dispatcher.service`, `NetworkManager-wait-online.service`, `bluetooth.service`, `tlp.service`
   - **User**: `pulseaudio.socket`, `pipewire.socket`, `p11-kit-server.socket`
4. **Standalone External Monitor Hotplug Daemon**
   - Installs `~/.local/bin/monitor-hotplug.sh` and `~/.config/monitor-hotplug.conf`.
   - Zero dependency on Polybar or external scripts; single-instance via `flock`.
   - Watches DRM hotplug events via `udevadm monitor --udev --subsystem-match=drm` (with burst debounce, heartbeat, and lightweight fallback polling) using `xrandr --current` to avoid flicker.
   - Supports `extend` (`right-of`, `left-of`, `above`, `below`) and `mirror` modes, automatically turns off unplugged outputs, rescues black screens, and supports one-shot reconcile (`monitor-hotplug.sh --sync`).

## Intentionally Excluded

- Personal user dotfiles (Bash, Xsession, Fcitx5, Picom, Rofi, i3, Polybar) and custom Polybar modules — bring your own dotfiles.
- Personal secrets, Wi-Fi PSKs, SSH keys, shell history, and wallpapers.

## Usage

```bash
chmod +x ./arch-auto-setup.sh
./arch-auto-setup.sh [OPTIONS]
```

### CLI Flags

| Flag | Description |
| --- | --- |
| `--dry-run` | Preview every action without modifying files, packages, or services |
| `--only-hotplug` | Install only `~/.local/bin/monitor-hotplug.sh` and `~/.config/monitor-hotplug.conf` into `$HOME` (no `sudo`, `pacman`, or `systemctl`) |
| `--skip-system` | Skip `/etc` configuration, LightDM verification, and user groups |
| `--skip-packages` | Skip `pacman`/AUR package installation and Nerd Font setup |
| `--skip-services` | Skip enabling system and user `systemd` units |
| `-h`, `--help` | Show usage information and exit |

### Examples

```bash
# Preview all actions safely
./arch-auto-setup.sh --dry-run

# Run full Arch setup
./arch-auto-setup.sh

# Install only the standalone monitor hotplug daemon & config
./arch-auto-setup.sh --only-hotplug

# Test hotplug installation in an isolated directory
HOME=/tmp/test-home ./arch-auto-setup.sh --only-hotplug

# Install packages and hotplug daemon without touching /etc or services
./arch-auto-setup.sh --skip-system --skip-services
```

## Post-Install Notes

- Start the monitor hotplug daemon in your WM config (e.g. i3):
  ```text
  exec --no-startup-id $HOME/.local/bin/monitor-hotplug.sh
  ```
- Edit `~/.config/monitor-hotplug.conf` to change `MODE`, `POS`, `PRIMARY_PREF`, `HOTPLUG`, or per-output `RES_<OUTPUT>` overrides, then run `~/.local/bin/monitor-hotplug.sh --sync`.
- Existing modified files are automatically backed up with a `*.bak.<timestamp>` suffix before being overwritten.
