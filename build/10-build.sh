#!/usr/bin/bash

# Stage custom/ files into the image
# Install additional packages and services

set -eoux pipefail
shopt -s nullglob   # so empty custom/ subdirs don't break the cp/find globs

# shellcheck source=build/helpers/copr.sh
source /ctx/build/helpers/copr.sh

# # Bluefin "common" already included in base image.
# # Uncomment these lines and the matching COPY --from line in Containerfile if using a non-Bluefin base
# echo "::group:: Copy Bluefin Config from Common"
# mkdir -p /usr/share/ublue-os/just/
# shopt -s nullglob
# cp -r /ctx/oci/common/bluefin/usr/share/ublue-os/just/* /usr/share/ublue-os/just/
# shopt -u nullglob
# echo "::endgroup::"

echo "::group:: Stage custom/ files"

# Add custom Brewfiles alongside Bluefin's
mkdir -p /usr/share/ublue-os/homebrew/
cp /ctx/custom/brew/*.Brewfile /usr/share/ublue-os/homebrew/

# Concatenate ujust recipes into 60-custom.just to be imported by Bluefin's 00-entry.just
mkdir -p /usr/share/ublue-os/just/
find /ctx/custom/ujust -iname '*.just' -exec printf "\n\n" \; -exec cat {} \; >> /usr/share/ublue-os/just/60-custom.just

mkdir -p /etc/flatpak/preinstall.d/
cp /ctx/custom/flatpaks/*.preinstall /etc/flatpak/preinstall.d/

echo "::endgroup::"

echo "::group:: Install packages"

dnf5 install -y sshfs
copr_install_isolated "scottames/ghostty" ghostty

echo "::endgroup::"

echo "::group:: System configuration"

systemctl enable podman.socket

# Set Ghostty as GNOME's default terminal for Ctrl+Alt+T and Files' "Open Terminal"
mkdir -p /etc/dconf/db/local.d/
cat > /etc/dconf/db/local.d/01-default-terminal << 'EOF'
[org/gnome/desktop/default-applications/terminal]
exec='ghostty'
exec-arg=''
EOF
dconf update

# Mask unreliable AMD eDP self-refresh modes on Phoenix/RDNA 3 iGPUs
# (e.g. Framework 13 780M) via amdgpu.dcdebugmask=0x610:
#   0x010 PSR          — masked: DMCUB firmware hang that freezes the desktop
#                        when COSMIC triggers atomic_commit(ALLOW_MODESET) on
#                        udev events (cosmic-comp issues/2375, PR/2382)
#   0x200 PSR-SU       — masked: leaving this enabled in the 0x410 battery-
#                        reclaim experiment reproduced the same black screen;
#                        PSR-SU must remain disabled on this hardware setup
#   0x400 Panel Replay — masked: HP dock HPD IRQ storm (MST link_index=5)
#                        corrupts self-refresh state transitions and makes the
#                        internal eDP panel physically cycle 8s-on/16s-off
#                        (OS-invisible; every software channel reads flat)
# Safe to apply on non-AMD hardware (it's a no-op). See:
#   https://github.com/pop-os/cosmic-comp/issues/2375
#   https://github.com/pop-os/cosmic-comp/pull/2382
# bootc parses /usr/lib/bootc/kargs.d as TOML requiring kargs = ["..."]:
#   https://bootc.dev/bootc/building/kernel-arguments.html
# A bare `karg=value` line is silently ignored, so the source file must
# stay valid TOML (see build/helpers/kargs.d/99-amdgpu-psr.toml).
mkdir -p /usr/lib/bootc/kargs.d
install -m 0644 /ctx/build/helpers/kargs.d/99-amdgpu-psr.toml /usr/lib/bootc/kargs.d/99-amdgpu-psr.toml
# Guard the delivery contract: bootc SILENTLY ignores kargs.d files that do
# not define a kargs TOML array, so a broken file builds cleanly and delivers
# nothing (this exact failure shipped undetected until 2026-12). Fail instead.
for kargfile in /usr/lib/bootc/kargs.d/*; do
    [ -f "$kargfile" ] || continue
    grep -qE '^[[:space:]]*kargs[[:space:]]*=' "$kargfile" || {
        echo "ERROR: $kargfile does not define kargs = [...] — bootc will silently ignore it" >&2
        exit 1
    }
done

# Disable cosmic-comp direct scanout to work around an AMD Phoenix
# firmware bug that causes a black screen after login. The env var
# must be set on the cosmic-greeter.service unit (not via
# /usr/lib/environment.d/) because greetd is a system service and
# does not inherit user-level environment.d entries. The env var is
# inherited by the spawned cosmic-greeter-start process and the user
# session. The drop-in with this env var is installed by
# build/30-cosmic-desktop.sh at:
#   build/helpers/cosmic-greeter.service.d/10-holdfast-restart.conf
# Confirmed working on Fedora COSMIC Atomic (Ryzen 7 7840U) and our
# AMD 780M. See:
#   https://www.reddit.com/r/Fedora/comments/1vhwa1h/
#   https://github.com/pop-os/cosmic-comp/issues/2375

echo "::endgroup::"

# Restore default glob behavior
shopt -u nullglob

echo "Build complete!"
