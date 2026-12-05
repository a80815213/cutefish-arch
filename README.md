# cutefish-arch

Cutefish ISO builder for CachyOS. Uses the pacman packages from
[cutefish-cachyos](https://github.com/a80815213/cutefish-cachyos) instead of
extracting pre-compiled binaries from a Beta1 ISO.

## How it works

The ISO build adds the cutefish-cachyos repository to pacman.conf and installs
packages via pacman during the build phase. This means:

- No binary extraction from ISO images
- No architecture mismatch issues
- Packages are signed and versioned like any other pacman package
- Updates are just `pacman -Syu`

## Build

```bash
# Clone this repo and cutefish-cachyos
git clone https://github.com/a80815213/cutefish-arch.git
git clone https://github.com/a80815213/cutefish-cachyos.git

# Build the ISO
cd cutefish-arch
./build-iso.sh ../cutefish-cachyos
```

## Repo layout

- `packages.x86_64` — pacman packages to install (just `cutefish-desktop`)
- `airootfs/etc/pacman.conf` — adds the cutefish-cachyos repo
- `build-iso.sh` — main build script

## License

MIT
