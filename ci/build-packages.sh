#!/usr/bin/env bash
# Builds the Cutefish packages, in dependency order, inside an Arch Linux
# container. Run as root; makepkg itself runs as the unprivileged `builder`.
#
#   ci/build-packages.sh                 # every package
#   ci/build-packages.sh cutefish-core   # just this one, and its own deps must
#                                        # already be in out/repo
#
# Each package is installed into the container before the next one is built,
# and added to out/repo, so a package built here satisfies the ones that need
# it without waiting for a published repository.
set -Eeuo pipefail

SRC="${SRC:-/src}"
OUT="${OUT:-/out}"
REPO="$OUT/repo"
BUILDER=builder
WORK="/home/$BUILDER"

# Dependency order: a package appears after everything it links or needs.
ORDER=(
  lzfse
  cutefish-toolkit
  cutefish-framework
  cutefish-ghostty-vt
  cutefish-icon-theme
  cutefish-wallpapers
  cutefish-plymouth-theme
  cutefish-core
  cutefish-qt-plugins
  cutefish-compositor
  cutefish-dm
  cutefish-filemanager
  cutefish-terminal
  cutefish-settings
  cutefish-system-monitor
  cutefish-text-editor
  cutefish-calculator
  cutefish-clock
  cutefish-disk-utility
  cutefish-preview
  cutefish-video-player
  cutefish-calendar
  xdg-desktop-portal-cutefish
  # Arke is a standalone third-party app; the metapackage pulls it in.
  arke
  cutefish-desktop
  cutefish-computer-use
  cutefish-installer
)

say() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }

say "toolchain"

# A transaction that installs or upgrades the linux package ends with the
# mkinitcpio hook (Exec = /usr/bin/mkinitcpio -p linux, AbortOnFailure).
# In a container that hook cannot work: kmod cannot query a kernel that
# is not running, so mkinitcpio dies with "Cannot acquire used modules"
# and pacman aborts the whole transaction. Hand mkinitcpio a configuration
# with no autodetect modules so the hook still exits 0 and the transaction
# completes; only files on disk are needed to build.
cat > /etc/mkinitcpio.conf <<'EOF'
MODULES=()
BINDS=(/etc/mkinitcpio.d/*)
FILES=()
HOOKS=(base)
COMPRESSION=zstd
EOF

pacman -Syu --noconfirm --needed base-devel sudo git >/dev/null

# Pacman hooks are written for real machines: they load kernel modules,
# restart daemons, rebuild the initramfs and refresh caches. In a container
# none of that works, and a hook that fails marks the whole transaction as
# failed -- makepkg then aborts even though every package installed fine.
# The build only needs files on disk, so every hook is removed once.
for d in /usr/share/libalpm/hooks /usr/share/alpm/hooks /etc/pacman.d/hooks; do
  for f in "$d"/*.hook; do rm -f "$f" 2>/dev/null; done
done

if ! id "$BUILDER" >/dev/null 2>&1; then
  useradd -m -G wheel -s /bin/bash "$BUILDER"
  printf '%s ALL=(ALL) NOPASSWD: ALL\n' "$BUILDER" > /etc/sudoers.d/10-builder
  chmod 440 /etc/sudoers.d/10-builder
fi

# GPG signing: set up builder's keyring if a signing key was provided.
if [ -n "${GPG_KEYID:-}" ] && [ -f "${GPG_KEY_FILE:-/src/.gpg-key}" ]; then
  say "setting up GPG signing for $BUILDER"
  KEY_HOME="$WORK/.gnupg"
  install -d -o "$BUILDER" -g "$BUILDER" -m 700 "$KEY_HOME"
  cp "${GPG_KEY_FILE:-/src/.gpg-key}" "$WORK/gpg-key.asc"
  chown "$BUILDER:$BUILDER" "$WORK/gpg-key.asc"
  sudo -u "$BUILDER" gpg --batch --homedir "$KEY_HOME" \
    --import "$WORK/gpg-key.asc"
  # Trust the key so gpg doesn't prompt
  KEY_FP=$(sudo -u "$BUILDER" gpg --homedir "$KEY_HOME" \
    --list-secret-keys --with-colons 2>/dev/null \
    | awk -F: '/^fpr:/{print $10; exit}')
  if [ -n "$KEY_FP" ]; then
    printf "%s:6:
" "$KEY_FP" | sudo -u "$BUILDER" \
      gpg --homedir "$KEY_HOME" --import-ownertrust 2>/dev/null
  fi
  # Configure makepkg to sign packages: source default config, add signing
  cat /etc/makepkg.conf > "$WORK/.makepkg.conf.sign"
  printf '\nPkgSign = yes\nPGPKey = %s\n' "$GPG_KEYID" >> "$WORK/.makepkg.conf.sign"
  chown "$BUILDER:$BUILDER" "$WORK/.makepkg.conf.sign"
fi

install -d -o "$BUILDER" -g "$BUILDER" "$REPO" "$WORK/pkgs"

# The repository of what this run has built so far. Without it, building
# cutefish-core would need cutefish-toolkit from somewhere else. It is only
# added to pacman.conf once it holds a database: a section pointing at a
# missing database makes every transaction fail, not just this one.
# Signing: makepkg signs packages when GPG_KEYID is set.
# The local build repo always uses SigLevel = Never (it is only used
# during the build, not by end users). Package signing is done by
# makepkg, not repo-add.
SIGLEVEL="Never"
REPO_ADD_ARGS="-q -R"

add_local_repo() {
  grep -q '^\[cutefish-local\]' /etc/pacman.conf && return 0
  printf '\n[cutefish-local]\nSigLevel = %s\nServer = file://%s\n' "$SIGLEVEL" "$REPO" \
    >> /etc/pacman.conf
}

# A repository restored from a previous run: register it up front so its
# packages can be installed by name, and let the loop below reuse them
# instead of compiling Skia again.
if [ -f "$REPO/cutefish-local.db.tar.zst" ]; then
  add_local_repo
  pacman -Syy --noconfirm >/dev/null
fi

rm -rf "$WORK/packaging"
cp -a "$SRC/packaging" "$WORK/packaging"
chown -R "$BUILDER:$BUILDER" "$WORK"

WANT=("$@")
wanted() {
  (( ${#WANT[@]} == 0 )) && return 0
  local p
  for p in "${WANT[@]}"; do
    [[ "$p" == "$1" ]] && return 0
  done
  return 1
}

built=()
failed=()
verify_failed=0
for pkg in "${ORDER[@]}"; do
  wanted "$pkg" || continue

  # A package an earlier run already built is reused as it is: rebuilding it
  # would mean compiling Skia again for nothing. The cached file must match
  # the current PKGBUILD's pkgver/pkgrel, otherwise the PKGBUILD was changed
  # (a dependency fixed, a patch added) and the cached build is stale —
  # reusing it would publish the old package forever.
  pkgver=$(sed -n 's/^pkgver=//p' "$WORK/packaging/$pkg/PKGBUILD" | tr -d "'")
  pkgrel=$(sed -n 's/^pkgrel=//p' "$WORK/packaging/$pkg/PKGBUILD" | tr -d "'")
  if (( ${#WANT[@]} == 0 )) &&
     ls "$REPO"/"${pkg}-${pkgver}-${pkgrel}-"*.pkg.tar.zst >/dev/null 2>&1; then
    say "reusing $pkg ($pkgver-$pkgrel)"
    pacman -S --noconfirm --needed "$pkg" >/dev/null
    built+=("$pkg")
    continue
  fi

  say "building $pkg"
  if ! ( cd "$WORK/packaging/$pkg" &&
         sudo -u "$BUILDER" env PKGDEST="$WORK/pkgs" \
           makepkg -f --syncdeps --noconfirm --nocheck ); then
    printf '\033[31m==> %s FAILED\033[0m\n' "$pkg"
    failed+=("$pkg")
    break
  fi

  # Publish into the local repository, then install, so the next package can
  # resolve this one by name. Only this package's file is copied: the
  # previous ones are already in the repository, and copying them again makes
  # repo-add re-register entries it already holds. Debug packages stay out of
  # the repository; they are only built because makepkg makes them by default.
  copied=()
  for f in "$WORK"/pkgs/*.pkg.tar.zst; do
    case "$(basename "$f")" in
      *-debug-*) continue ;;
      "${pkg}-"*)
        # A signature left over from an earlier build of the same file name
        # would make pacman -U verify against a key this container does not
        # have. The package is signed again after the loop.
        rm -f "$REPO/$(basename "$f").sig"
        cp "$f" "$REPO"/; copied+=("$REPO/$(basename "$f")")
        ;;
    esac
  done
  (( ${#copied[@]} )) || { printf '\033[31m==> %s produced no package\033[0m\n' "$pkg"; failed+=("$pkg"); break; }
  chown "$BUILDER:$BUILDER" "${copied[@]}"
  sudo -u "$BUILDER" repo-add $REPO_ADD_ARGS "$REPO/cutefish-local.db.tar.zst" \
    "${copied[@]}"
  add_local_repo
  pacman -Syy --noconfirm >/dev/null
  # The package was copied in without a signature (the stale one was removed
  # above), so pacman installs it without trying to verify against the key.
  pacman -U --noconfirm "${copied[@]}" >/dev/null

  built+=("$pkg")
done

# Debug packages are not part of the repository: nothing installs them and
# they double the published size. Drop whatever an earlier run left behind
# and rebuild the database so it stops listing them.
if ls "$REPO"/*-debug-*.pkg.tar.zst >/dev/null 2>&1; then
  say "dropping debug packages"
  rm -f "$REPO"/*-debug-*.pkg.tar.zst "$REPO"/*-debug-*.pkg.tar.zst.sig
  rm -f "$REPO"/cutefish-local.db "$REPO"/cutefish-local.db.tar.zst \
        "$REPO"/cutefish-local.db.tar.zst.old \
        "$REPO"/cutefish-local.files "$REPO"/cutefish-local.files.tar.zst \
        "$REPO"/cutefish-local.files.tar.zst.old
  sudo -u "$BUILDER" repo-add -q "$REPO/cutefish-local.db.tar.zst" \
    "$REPO"/*.pkg.tar.zst
fi

# Sign packages with GPG (inside container where gpg and key are available)
if [ -n "${GPG_KEYID:-}" ] && [ -f "${GPG_KEY_FILE:-/src/.gpg-key}" ]; then
  say "signing packages"
  KEY_HOME="$WORK/.gnupg"
  # Check the key is actually available (not just that files exist)
  if sudo -u "$BUILDER" gpg --batch --homedir "$KEY_HOME" \
       --list-secret-keys --with-colons 2>/dev/null | grep -q '^sec:'; then
    SIG_COUNT=0
    for f in "$REPO"/*.pkg.tar.zst; do
      if sudo -u "$BUILDER" gpg --batch --homedir "$KEY_HOME" \
           --detach-sign --output "$f.sig" "$f" 2>/dev/null; then
        SIG_COUNT=$((SIG_COUNT + 1))
      else
        say "failed to sign $(basename "$f")"
      fi
    done
    say "signing done: $SIG_COUNT signatures"
  else
    say "GPG key not found in container keyring, skipping signing"
  fi
fi

say "packages"
if (( ${#built[@]} )); then
  for f in "$REPO"/*.pkg.tar.zst; do
    printf '  %-46s %8s\n' "$(basename "$f")" \
      "$(du -h "$f" | cut -f1)"
  done
  ( cd "$REPO" && sha256sum ./*.pkg.tar.zst > SHA256SUMS )
fi

# Compiling is not integrating: check the session entry, the display manager
# and the libraries before calling this a success. Only a full build can be
# checked this way: a partial rebuild installs just the packages it was asked
# for, so the rest of the desktop is legitimately absent from the container.
if (( ${#WANT[@]} == 0 )); then
  say "verifying the install"
  bash "$SRC/ci/verify-install.sh" || verify_failed=1
else
  say "partial build (${WANT[*]}): skipping the whole-install verification"
fi

if (( ${#failed[@]} )) || (( verify_failed )); then
  printf '\n\033[31mBUILD_FAILED%s\033[0m\n' \
    "$( (( ${#failed[@]} )) && printf ': %s' "${failed[*]}" )"
  exit 1
fi
printf '\nBUILD_OK: %s\n' "${built[*]}"
