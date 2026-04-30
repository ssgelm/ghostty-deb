# ghostty-deb

Debian packaging for [Ghostty](https://ghostty.org/), a fast, feature-rich,
cross-platform terminal emulator.

This is an **unofficial** package. It is not affiliated with the Ghostty
project or the Debian project.

## Requirements

- Debian trixie (or similar) amd64 or arm64
- `curl`, `tar`, `git`, `fakeroot`, `dpkg-dev`, `debhelper`

## Usage

### Install build dependencies

```sh
make install-build-deps
```

This uses `mk-build-deps` to install a tracked meta-package, which can be
cleanly removed later with `apt-get autoremove`.

### Build the package

```sh
make
```

This will:

1. Download the Ghostty source tarball from `release.files.ghostty.org`
2. Read the required Zig version from the source and download it from
   `ziglang.org` — no system Zig installation needed
3. Pre-fetch all Zig package dependencies into an offline cache
4. Build the `.deb` using standard Debian tooling (`dpkg-buildpackage`)

The resulting `.deb` and `-dbgsym.deb` appear in the current directory.

### Install

```sh
sudo dpkg -i ghostty_*.deb
```

### Clean up

```sh
make clean       # remove build tree; keep downloaded tarballs
make distclean   # remove everything including downloaded tarballs
```

## Overriding defaults

```sh
make GHOSTTY_VERSION=1.3.0 PACKAGE_REVISION=2 DEB_DISTRIBUTION=trixie
```

| Variable | Default | Description |
|---|---|---|
| `GHOSTTY_VERSION` | `1.3.1` | Upstream version to build |
| `PACKAGE_REVISION` | `1` | Debian package revision |
| `DEB_DISTRIBUTION` | `unstable` | Target distribution in changelog |
| `MAINTAINER_NAME` | from `git config` | Maintainer name |
| `MAINTAINER_EMAIL` | `ssgelm@debian.org` | Maintainer email |

## Notes

- Zig is downloaded into the build tree and not installed system-wide.
  No custom apt repositories are required.
- The build is fully offline after the dependency fetch step, following
  the approach recommended in Ghostty's
  [PACKAGING.md](https://github.com/ghostty-org/ghostty/blob/main/PACKAGING.md).
- Bundled C libraries (freetype, harfbuzz, fontconfig, etc.) are compiled
  from source by Zig rather than linked dynamically. This keeps the
  build dependency list short and makes the package portable across
  Debian releases.
- The `g/ghostty` terminfo entry is omitted — it conflicts with
  `ncurses-term`. The `xterm-ghostty` entry is included.
