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
make clean       # remove build tree
make distclean   # also remove downloaded tarballs
```

## Overriding defaults

```sh
make GHOSTTY_VERSION=1.3.0 PACKAGE_REVISION=2 DEB_DISTRIBUTION=trixie
```

| Variable | Default | Description |
|---|---|---|
| `GHOSTTY_VERSION` | `1.3.1` | Upstream version to build |
| `PACKAGE_REVISION` | `2` | Debian package revision |
| `DEB_DISTRIBUTION` | `unstable` | Target distribution in changelog |
| `MAINTAINER_NAME` | from `git config` | Maintainer name |
| `MAINTAINER_EMAIL` | from `git config` | Maintainer email |

## Building with Docker

To build against a specific Debian release without affecting your host system,
use the Docker target. This uses the official Debian Docker images as bases.

```sh
make docker-package                            # defaults to trixie
make docker-package DEBIAN_RELEASE=trixie
make docker-package DEBIAN_RELEASE=forky
```

Supported releases: `trixie`, `forky`.

The first run builds a Docker image containing the pre-installed build
environment for that release (the slow step). Subsequent runs for the same
release reuse the cached image and only re-run the package build.

Built packages are written to `artifacts/<release>/`.

Package versions carry a suffix for the Debian release they were built for, so
that upgrading from trixie to forky also upgrades the package:

| Release | Example version |
|---|---|
| trixie (13) | `1.3.1-2+deb13` |
| forky (14) | `1.3.1-2+deb14` |

Builds for any other `DEB_DISTRIBUTION`, including the default `unstable`, have
no suffix.

## Continuous integration and releases

GitHub Actions builds the package for Debian trixie and forky natively on
amd64 and arm64 for every pull request and push to `main`, then tests
installing it in a clean container. The `.deb` files are available as workflow
artifacts.

To publish a release, set `GHOSTTY_VERSION` and `PACKAGE_REVISION` in the
`Makefile`, commit, and push a matching tag:

```sh
git tag "v$(make -s print-version)"      # e.g. v1.3.1-2
git push origin "v$(make -s print-version)"
```

The tag must match the package version, without the distribution suffix, or the
build fails. A successful build creates a GitHub release with the packages for
both Debian releases and architectures and a `SHA256SUMS` file.

### Packagecloud

After the GitHub release is created, the `ghostty` packages are published to
Packagecloud for Debian trixie and forky. Debug symbols are only available from
the GitHub release.

Packagecloud measures peak storage, so each superseded package is deleted
before its replacement is uploaded. That package is briefly unavailable from
the repository in between. All checks run before the first deletion, and
publishing refuses to replace a newer version with an older one. If the job
fails part way, re-run it to resume. Older versions remain available from
GitHub releases.

Publishing uses the `packagecloud` GitHub Actions environment, which only
allows `v*` tags and needs two secrets: a Packagecloud API token, and the
destination in `owner/repository` format.

```sh
gh secret set PACKAGECLOUD_TOKEN --env packagecloud --repo ssgelm/ghostty-deb
gh secret set PACKAGECLOUD_REPOSITORY --env packagecloud --repo ssgelm/ghostty-deb
```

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
