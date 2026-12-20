#!/bin/bash

set -ouex pipefail

###############################################################################
# Niri Desktop Stack
###############################################################################
# Installs niri (scrollable-tiling Wayland compositor) alongside GNOME, plus:
#   - DMS (Dux Modular Shell)  - Material 3 shell for niri (ex-DankMaterialShell)
#   - dux-greeter              - greetd-based greeter (replaces GDM)
#   - dux-files                - Dux Labs file manager
#
# Static configuration for these lives in system_files/ and is overlaid by
# build.sh after this script runs:
#   /etc/greetd/config.toml             - greetd session
#   /usr/lib/tmpfiles.d/greetd-dms.conf - greetd /var content (bootc lint)
#
# The 'greeter' user and /var/cache/dms-greeter are declared by the dux-greeter
# RPM's own sysusers.d/tmpfiles.d (still named dms-greeter.conf) — do not
# redeclare them here.
###############################################################################

# shellcheck source=/dev/null
source /ctx/copr-helpers.sh

echo "::group:: Install niri and Wayland utilities"

# niri: Wayland compositor, installed from source repo for fresher version
# wl-mirror: mirror screen during presentations
# wtype: Wayland keyboard to paste from launcher
# hunspell-fr: French dictionary for electron apps like clickup
# xwayland-satellite: XWayland support
# adw-gtk3-theme: used by DMS to theme gtk system apps
copr_install_isolated "yalter/niri" niri
dnf5 install -y \
  xwayland-satellite \
  wl-mirror \
  wtype \
  hunspell-fr \
  adw-gtk3-theme

echo "niri stack installed"

# niri ships a wiki doc file with a non-ASCII hyphen (U+2010) in its name:
# Layer‐Shell-Components.md — ostree refuses to deploy it under a C locale.
find /usr/share/doc/niri -name "*" | python3 -c "
import sys, os
for f in sys.stdin:
    f = f.rstrip()
    if any(ord(c) > 127 for c in f):
        os.remove(f)
        print(f'Removed non-ASCII filename: {f!r}')
"

echo "::endgroup::"

echo "::group:: Install DMS (Dux Modular Shell)"

# The base image lags Fedora updates (bluefin-dx is rebuilt on its own cadence),
# but the DMS COPRs build against *current* Fedora. dux-qt-runtime links Qt
# private-API symbols, and qt6-qtbase 6.11.2 promoted
# QUntypedPropertyBinding(QPropertyBindingPrivate*) from @Qt_6.11_PRIVATE_API to
# the public @Qt_6 set. RPM dependencies only track whole symbol-version sets,
# so the mismatch installs cleanly and fails at runtime: the shell exits 127,
# the greeter UI never starts, niri quits, greetd hits its restart limit, and
# the machine boots to a black screen. Keep Qt aligned with the COPRs.
dnf5 -y upgrade 'qt6-*'

# DankMaterialShell became Dux Modular Shell (DMS 2.0) and moved from the
# AvengeMedia COPRs to Dux Labs. dms lives in duxlabs/dms; dux-qt-runtime, the
# greeter, dux-files, dux-gop and ghostty live in duxlabs/dux-repo (added
# automatically as a coprdep when enabling duxlabs/dms).
# Disable the main repo after enable; reference both sections explicitly on install.
#
# Binaries and units kept their names (dms, dms-greeter, dms.service); only
# packages were renamed: dms-greeter -> dux-greeter, dgop -> dux-gop.
# dux-gop (system monitor backend) is no longer pulled in by dms, so name it.
# dux-files provides `dfiles`. It is not made the default folder handler or
# file-chooser portal, so GNOME keeps Nautilus.
dnf5 -y copr enable duxlabs/dms
dnf5 -y copr disable duxlabs/dms
dnf5 -y install \
  --enablerepo=copr:copr.fedorainfracloud.org:duxlabs:dms \
  --enablerepo=coprdep:copr.fedorainfracloud.org:duxlabs:dux-repo \
  dms \
  dux-greeter \
  dux-gop \
  dux-files \
  ghostty

dnf5 remove -y alacritty

# Gate the build on the Qt runtime actually loading. A Qt ABI mismatch is
# invisible to dnf5 -- it resolves and installs fine, then the desktop never
# comes up. DMS 2.2 replaced the quickshell binary with dux-qt-runtime, a
# Quickshell fork shipped only as a library; `dms qs` is its qs-style entry point.
if ! qs_version=$(dms qs --version 2>&1); then
  echo "ERROR: dux-qt-runtime cannot start -- Qt ABI mismatch:" >&2
  echo "$qs_version" >&2
  exit 1
fi
echo "dux-qt-runtime smoke test passed: $qs_version"

echo "DMS installed"
echo "::endgroup::"

echo "::group:: Configure Display Manager (greetd + dux-greeter)"

# Replace GDM with greetd (disable first so the display-manager symlink is free).
# greetd's session config is overlaid from system_files by build.sh.
systemctl disable gdm
systemctl enable greetd

echo "greetd enabled"
echo "::endgroup::"

echo "::group:: Enable DMS as niri shell (system-wide user service)"

# Equivalent of: systemctl --user add-wants niri.service dms.service
# Done system-wide via /usr/lib/systemd/user/ so it applies to all users
mkdir -p /usr/lib/systemd/user/niri.service.wants
ln -sf /usr/lib/systemd/user/dms.service \
  /usr/lib/systemd/user/niri.service.wants/dms.service

echo "DMS wired to niri.service"
echo "::endgroup::"

echo "Niri desktop stack installation complete!"
