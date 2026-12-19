#!/usr/bin/env bash
# Checks that the packages just built actually integrate into the system they
# were installed into. Run as root, after build-packages.sh has installed them.
#
# A desktop environment that compiles is not the same as one that appears: the
# session entry, the platform theme, the greeter account and the portal
# backend each fail silently and leave the user with a black screen or with
# their old desktop. This script is what catches that.
set -uo pipefail

pass=0
fail=0

check() {
  local desc="$1" cmd="$2"
  if eval "$cmd" >/dev/null 2>&1; then
    printf '  ok    %s\n' "$desc"
    pass=$((pass+1))
  else
    printf '  FAIL  %s\n' "$desc"
    fail=$((fail+1))
  fi
}

echo "session entry"
check "cutefish-wayland.desktop exists" \
  '[ -f /usr/share/wayland-sessions/cutefish-wayland.desktop ]'
check "its Exec= launches the Cutefish session" \
  'grep -qE "^Exec=.*cutefish-(session|wayland-session)" /usr/share/wayland-sessions/cutefish-wayland.desktop'
check "cutefish-session is on PATH" 'command -v cutefish-session'
check "cutefish-compositor is on PATH" 'command -v cutefish-compositor'

echo "display manager"
check "cutefish-dm unit installed" \
  '[ -f /usr/lib/systemd/system/cutefish-dm.service ]'
check "its EnvironmentFile points at the Arch locale path" \
  'grep -q "/etc/locale.conf" /usr/lib/systemd/system/cutefish-dm.service'
check "PAM stack for the dm is installed" \
  '[ -f /etc/pam.d/cutefish-dm ]'
check "PAM stack for the greeter is installed" \
  '[ -f /etc/pam.d/cutefish-dm-greeter ]'
check "greeter account definition is installed" \
  '[ -f /usr/lib/sysusers.d/cutefish-greeter.conf ]'

echo "portal"
check "cutefish portal backend is installed" \
  'pkg-config --exists xdg-desktop-portal-cutefish 2>/dev/null || \
   [ -f /usr/lib/xdg-desktop-portal/portal-cutefish.portal ] || \
   [ -f /usr/share/xdg-desktop-portal/portal-cutefish.portal ] || \
   [ -f /usr/share/xdg-desktop-portal/portals/cutefish.portal ]'

echo "Qt platform theme"
check "platformtheme plugin is installed" \
  'ls /usr/lib/qt6/plugins/platformthemes/ 2>/dev/null | grep -q cutefish || \
   ls /usr/lib/qt/plugins/platformthemes/ 2>/dev/null | grep -q cutefish'

echo "arke"
check "arke binary is on PATH" 'command -v arke'
check "arke --version reports a version" 'arke --version 2>/dev/null | grep -q "^arke "'
check "arke desktop entry installed" '[ -f /usr/share/applications/io.github.koimsurai.Arke.desktop ]'
check "arke reports itself as package-managed" 'grep -qx archlinux /usr/share/arke/packaged-by'

echo "libraries the desktop links"
# The build container disables every pacman hook, including the one that
# refreshes ldconfig after an install; without this the loader cache is
# stale and ldd reports libraries that are actually there as missing.
ldconfig >/dev/null 2>&1 || true
# ldd on every binary of the desktop, not just one of them: a single
# unresolved library is a crash on the first launch, not a warning.
missing=0
for bin in /usr/bin/cutefish-* /usr/lib/cutefish-core/* /usr/bin/arke /usr/bin/arke-video-host; do
  [ -f "$bin" ] || continue
  case "$bin" in *.so) continue ;; esac
  # ldd only speaks ELF: a shell wrapper such as cutefish-wayland-session
  # is a script, not a binary, and ldd fails on it by design.
  head -c 2 "$bin" 2>/dev/null | grep -q "^#!" && continue
  if ! ldd "$bin" >/dev/null 2>&1; then
    printf '  FAIL  %s does not run\n' "$bin"
    fail=$((fail+1))
    missing=$((missing+1))
  fi
done
if (( missing == 0 )); then
  printf '  ok    every cutefish binary resolves its libraries\n'
  pass=$((pass+1))
fi

echo
if (( fail == 0 )); then
  printf 'VERIFY_OK (%d checks)\n' "$pass"
  exit 0
fi
printf 'VERIFY_FAILED (%d ok, %d failed)\n' "$pass" "$fail"
exit 1
