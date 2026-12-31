GHOSTTY_VERSION   ?= 1.4.0
PACKAGE_REVISION  ?= 1
DEB_DISTRIBUTION  ?= unstable
DEBIAN_RELEASE    ?= trixie
MAINTAINER_NAME   ?= $(shell git config user.name 2>/dev/null || echo "Packager")
MAINTAINER_EMAIL  ?= $(shell git config user.email 2>/dev/null || echo "packager@localhost")

ARCH := $(shell dpkg --print-architecture)
ifeq ($(ARCH),amd64)
    ZIG_ARCH := x86_64
else ifeq ($(ARCH),arm64)
    ZIG_ARCH := aarch64
else
    $(error Unsupported architecture: $(ARCH). Supported: amd64, arm64)
endif

SOURCE_DIR     := ghostty-$(GHOSTTY_VERSION)
SOURCE_TARBALL := ghostty-$(GHOSTTY_VERSION).tar.gz
SOURCE_URL     := https://release.files.ghostty.org/$(GHOSTTY_VERSION)/$(SOURCE_TARBALL)
# Publishers' minisign keys, from Ghostty's PACKAGING.md and
# https://ziglang.org/download/
GHOSTTY_KEY    := RWQlAjJC23149WL2sEpT/l0QKy7hMIFhYdQOFy0Z7z7PbneUgvlsnYcV
ZIG_KEY        := RWSGOq2NVecA2UPNdBUZykf1CCb147pkmdtYxgb3Ti+JO/wCYvhbAb/U
ZIG_DIR        := $(SOURCE_DIR)/zig
ZIG_CACHE_DIR  := $(SOURCE_DIR)/zig-cache

# Builds for a Debian release get a version suffix so that they can coexist in
# one repository and sort correctly across distribution upgrades.
DISTRO_SUFFIX_trixie := +deb13
DISTRO_SUFFIX_forky  := +deb14
BASE_VERSION   := $(GHOSTTY_VERSION)-$(PACKAGE_REVISION)
DEB_VERSION    := $(BASE_VERSION)$(DISTRO_SUFFIX_$(DEB_DISTRIBUTION))

.PHONY: all package docker-package install-build-deps prepare clean distclean check-deps print-version print-deb-version

all: package

# Print the version without the distribution suffix (used for release tags)
print-version:
	@echo $(BASE_VERSION)

# Print the full package version for DEB_DISTRIBUTION
print-deb-version:
	@echo $(DEB_VERSION)

# Install build dependencies using mk-build-deps (devscripts), which creates a
# tracked meta-package that can be removed cleanly with apt-get autoremove.
install-build-deps: debian/control
	sudo apt-get install -y curl devscripts equivs minisign
	sudo mk-build-deps --install --remove \
	    --tool 'apt-get -y --no-install-recommends' \
	    debian/control

check-deps:
	@missing=""; \
	for tool in curl minisign tar dpkg-buildpackage dh fakeroot git; do \
	    command -v $$tool >/dev/null 2>&1 || missing="$$missing $$tool"; \
	done; \
	if [ -n "$$missing" ]; then \
	    echo "Missing required tools:$$missing"; \
	    echo "Run 'make install-build-deps' to install build dependencies."; \
	    exit 1; \
	fi
	@dpkg-checkbuilddeps debian/control 2>/dev/null || { \
	    echo "Unsatisfied build dependencies — run 'make install-build-deps'"; \
	    exit 1; \
	}
	@echo "All required tools and build dependencies present."

# Download ghostty source tarball
$(SOURCE_TARBALL):
	@echo "==> Downloading ghostty $(GHOSTTY_VERSION) source..."
	curl -fL --progress-bar -o $@ $(SOURCE_URL)

# Extract source tarball
$(SOURCE_DIR)/build.zig.zon: $(SOURCE_TARBALL)
	packaging/verify-download.sh $(SOURCE_TARBALL) $(SOURCE_URL).minisig $(GHOSTTY_KEY)
	@echo "==> Extracting ghostty source..."
	tar xf $(SOURCE_TARBALL)
	touch $@

# Determine required Zig version from source
.zig_version: $(SOURCE_DIR)/build.zig.zon
	@sed -n 's/[[:space:]]*\.minimum_zig_version[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' $< > $@
	@echo "==> Required Zig version: $$(cat $@)"

# Download and extract zig into source tree
$(ZIG_DIR)/zig: .zig_version
	$(eval ZIG_VERSION := $(shell cat .zig_version))
	$(eval ZIG_TARBALL := zig-$(ZIG_ARCH)-linux-$(ZIG_VERSION).tar.xz)
	$(eval ZIG_URL := https://ziglang.org/download/$(ZIG_VERSION)/$(ZIG_TARBALL))
	@if [ ! -f $(ZIG_TARBALL) ]; then \
	    echo "==> Downloading Zig $(ZIG_VERSION) for $(ZIG_ARCH)..."; \
	    curl -fL --progress-bar -o $(ZIG_TARBALL) $(ZIG_URL); \
	fi
	packaging/verify-download.sh $(ZIG_TARBALL) $(ZIG_URL).minisig $(ZIG_KEY)
	@echo "==> Extracting Zig..."
	mkdir -p $(ZIG_DIR)
	tar -xJf $(ZIG_TARBALL) -C $(ZIG_DIR) --strip-components=1

# Pre-fetch all Zig package dependencies into the offline cache
$(ZIG_CACHE_DIR)/.fetched: $(ZIG_DIR)/zig
	@echo "==> Fetching Zig dependencies (this may take a while)..."
	mkdir -p $(ZIG_CACHE_DIR)
	# Fetch git dependencies as tarballs of the same commit: Codeberg's git
	# endpoint is unreliable. Zig looks packages up by content hash, so the
	# build still only accepts the exact contents upstream pinned.
	sed -i -E 's|^git\+(https://[^?#]+)#([0-9a-f]{40})$$|\1/archive/\2.tar.gz|' \
	    $(SOURCE_DIR)/build.zig.zon.txt
	cd $(SOURCE_DIR) && \
	    ZIG_GLOBAL_CACHE_DIR=$(CURDIR)/$(ZIG_CACHE_DIR) \
	    PATH=$(CURDIR)/$(ZIG_DIR):$$PATH \
	    ./nix/build-support/fetch-zig-cache.sh
	packaging/repack-zig-cache.sh $(ZIG_CACHE_DIR)
	touch $@

# Set up debian directory and generate changelog
$(SOURCE_DIR)/debian/changelog: $(SOURCE_DIR)/build.zig.zon
	@echo "==> Setting up debian packaging..."
	mkdir -p $(SOURCE_DIR)/debian/source
	cp -rT debian $(SOURCE_DIR)/debian
	sed -i 's/^Maintainer:.*/Maintainer: $(MAINTAINER_NAME) <$(MAINTAINER_EMAIL)>/' \
	    $(SOURCE_DIR)/debian/control
	printf 'ghostty (%s) %s; urgency=medium\n\n  * Package ghostty %s.\n\n -- %s <%s>  %s\n' \
	    "$(DEB_VERSION)" \
	    "$(DEB_DISTRIBUTION)" \
	    "$(GHOSTTY_VERSION)" \
	    "$(MAINTAINER_NAME)" \
	    "$(MAINTAINER_EMAIL)" \
	    "$$(date -R)" \
	    > $(SOURCE_DIR)/debian/changelog

package: check-deps $(ZIG_CACHE_DIR)/.fetched $(SOURCE_DIR)/debian/changelog
	@echo "==> Building Debian package..."
	cd $(SOURCE_DIR) && dpkg-buildpackage -b --no-sign
	@echo ""
	@echo "==> Build complete! Package files:"
	@ls -lh ghostty_*.deb 2>/dev/null || true

docker-package:
	docker build \
	    --build-arg DEBIAN_RELEASE=$(DEBIAN_RELEASE) \
	    -t ghostty-deb:$(DEBIAN_RELEASE) \
	    .
	mkdir -p artifacts/$(DEBIAN_RELEASE)
	docker run --rm \
	    -v $(CURDIR)/artifacts/$(DEBIAN_RELEASE):/artifacts \
	    -e GHOSTTY_VERSION=$(GHOSTTY_VERSION) \
	    -e PACKAGE_REVISION=$(PACKAGE_REVISION) \
	    -e MAINTAINER_NAME="$(MAINTAINER_NAME)" \
	    -e MAINTAINER_EMAIL="$(MAINTAINER_EMAIL)" \
	    ghostty-deb:$(DEBIAN_RELEASE)

clean:
	rm -rf $(SOURCE_DIR) .zig_version

distclean: clean
	rm -f zig-*.tar.xz zig-*.tar.xz.minisig $(SOURCE_TARBALL) $(SOURCE_TARBALL).minisig
