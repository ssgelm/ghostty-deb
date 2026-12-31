ARG DEBIAN_RELEASE=trixie
FROM debian:${DEBIAN_RELEASE}

ARG DEBIAN_RELEASE
ENV DEBIAN_RELEASE=${DEBIAN_RELEASE}
ENV DEBIAN_FRONTEND=noninteractive

# Install base build tooling
RUN apt-get update && \
    apt-get install -y --no-install-recommends \
        ca-certificates curl minisign tar make git \
        fakeroot dpkg-dev debhelper devscripts equivs && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /build
COPY Makefile .
COPY debian/ debian/
COPY packaging/ packaging/

# Install package-specific build dependencies
RUN apt-get update && \
    mk-build-deps --install --remove \
        --tool 'apt-get -y --no-install-recommends' \
        debian/control && \
    rm -rf /var/lib/apt/lists/*

CMD make package DEB_DISTRIBUTION=${DEBIAN_RELEASE} && \
    mkdir -p /artifacts && \
    cp *.deb *.buildinfo *.changes /artifacts/
