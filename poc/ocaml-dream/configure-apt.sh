#!/bin/sh
set -eu
# Immutable repository contents; signatures remain verified. Only the snapshot's
# historical Release expiry is ignored, never TLS or signature verification.
rm -f /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources
case "$1" in
    debian)
        printf '%s\n' \
            'deb [check-valid-until=no] https://snapshot.debian.org/archive/debian/20261208T000000Z/ trixie main' \
            'deb [check-valid-until=no] https://snapshot.debian.org/archive/debian/20261208T000000Z/ trixie-updates main' \
            'deb [check-valid-until=no] https://snapshot.debian.org/archive/debian-security/20261208T000000Z/ trixie-security main' > /etc/apt/sources.list
        ;;
    ubuntu)
        printf '%s\n' \
            'deb [check-valid-until=no] https://snapshot.ubuntu.com/ubuntu/20261208T000000Z/ noble main universe' \
            'deb [check-valid-until=no] https://snapshot.ubuntu.com/ubuntu/20261208T000000Z/ noble-updates main universe' \
            'deb [check-valid-until=no] https://snapshot.ubuntu.com/ubuntu/20261208T000000Z/ noble-security main universe' > /etc/apt/sources.list
        ;;
    *) echo "Unsupported package snapshot: $1" >&2; exit 1 ;;
esac
printf '%s\n' 'Acquire::https::CaInfo "/etc/ssl/certs/ca-certificates.crt";' 'APT::Update::Error-Mode "any";' > /etc/apt/apt.conf.d/99locked-snapshots
apt-get update
