#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# make-sysroot.sh <preset>: build the preset's sysroot (sysroots/<name>.env
# and .list) for its architecture and pack it as
# out/archives/sysroot-<name>-<arch>.tar.zst. Called by
# utils/build-script --sysroot.
#
# The way Chromium makes its Debian sysroots, without installing anything:
#   1. apt, with a private configuration and an empty package database,
#      resolves the listed packages and what they depend on from the suite's
#      mirror for the target architecture, checking the Release signature
#      with Devuan's keyring (pinned by SHA-256);
#   2. apt-get download fetches each .deb and checks it against the signed
#      package index;
#   3. dpkg-deb -x unpacks them into the sysroot (no scripts run);
#   4. absolute symbolic links are made relative, so they point inside the
#      sysroot wherever it is unpacked.
#
# Needs: apt-get, dpkg-deb, curl, sha256sum, tar, zstd, GNU realpath. Runs on
# any Debian-like system for any target architecture. Each run writes a new
# folder; nothing is deleted.

set -eu

die() { echo "sysroot: $*" >&2; exit 1; }
say() { echo "sysroot: $*" >&2; }

root=$(cd "$(dirname "$0")/.." && pwd)
preset=${1:?usage: make-sysroot.sh <preset>}
tdir=$root/targets/$preset
[ -f "$tdir/target.env" ] || die "no targets/$preset"
# shellcheck disable=SC1090
. "$tdir/target.env"
: "${ARCH:?} ${SYSROOT:?}"
# shellcheck disable=SC1090
. "$root/sysroots/$SYSROOT.env"
[ "${KIND:-}" = freebsd ] && exec "$root/scripts/make-sysroot-freebsd.sh" "$preset"
list=$root/sysroots/$SYSROOT.list
[ -f "$list" ] || die "no sysroots/$SYSROOT.list"
for t in apt-get dpkg-deb curl sha256sum tar zstd realpath xargs; do
	command -v "$t" >/dev/null 2>&1 || die "needs $t"
done

out=${OUTROOT:-$root/out}
stamp=$(date -u +%Y%m%d-%H%M%S)
work=$out/sysroot-work/$SYSROOT-$ARCH-$stamp
sysroot=$out/sysroots/$SYSROOT-$ARCH-$stamp
archives=$out/archives
mkdir -p "$work/apt/lists/partial" "$work/apt/archives/partial" "$work/debs" "$sysroot" "$archives"
: >"$work/apt/status"

# 1. Devuan's keyring, then apt's view of the suite for this architecture.
say "keyring: $KEYRING_DEB"
curl -fsSL -o "$work/keyring.deb" "$MIRROR/$KEYRING_DEB" || die "can't download the keyring"
[ "$(sha256sum "$work/keyring.deb" | cut -d' ' -f1)" = "$KEYRING_SHA256" ] ||
	die "the keyring doesn't match its SHA-256 in sysroots/$SYSROOT.env"
dpkg-deb -x "$work/keyring.deb" "$work/keyring"
keyring=$work/keyring/usr/share/keyrings/devuan-archive-keyring.gpg
[ -f "$keyring" ] || die "no devuan-archive-keyring.gpg in the keyring package"

printf 'deb [arch=%s signed-by=%s] %s %s main\n' "$ARCH" "$keyring" "$MIRROR" "$SUITE" >"$work/apt/sources.list"
set -- -q -o "Dir::Etc::sourcelist=$work/apt/sources.list" -o Dir::Etc::sourceparts=- \
	-o "Dir::State::Lists=$work/apt/lists" -o "Dir::State::status=$work/apt/status" \
	-o "Dir::Cache=$work/apt/cache" -o "Dir::Cache::archives=$work/apt/archives" \
	-o "APT::Architecture=$ARCH" -o "APT::Architectures::=$ARCH" \
	-o Debug::NoLocking=1 -o APT::Install-Recommends=false -o APT::Get::List-Cleanup=false
# Debian 13's apt checks signatures with Sequoia (sqv), which rejects
# chimaera's signing key: its self-certification uses SHA-1. GnuPG's gpgv
# still accepts it; the keyring itself is pinned by SHA-256 above.
if command -v gpgv >/dev/null 2>&1; then
	set -- "$@" -o APT::Key::GPGVCommand=gpgv
fi
mkdir -p "$work/apt/cache"
say "apt: $SUITE ($ARCH) from $MIRROR"
apt-get "$@" update >"$work/apt-update.log" 2>&1 || { cat "$work/apt-update.log" >&2; die "apt-get update failed"; }

packages=$(sed 's/#.*//' "$list" | awk 'NF { print $1 }')
# shellcheck disable=SC2086
apt-get "$@" install --print-uris -qq $packages >"$work/uris" 2>"$work/resolve.log" ||
	{ cat "$work/resolve.log" >&2; die "apt can't resolve sysroots/$SYSROOT.list"; }
n=$(grep -c "^'" "$work/uris" || true)
[ "$n" -gt 0 ] || die "apt resolved no packages"
say "$n packages"

# 2 and 3. Download with apt, which checks each .deb against the signed
# package index, then unpack.
# File names are <name>_<version>_<arch>.deb, the epoch's colon as %3a.
sed -n "s/^'[^']*' \([^ ]*\)_\([^_ ]*\)_[^_ ]*\.deb .*/\1=\2/p" "$work/uris" | sed 's/%3a/:/g' >"$work/wanted"
[ "$(wc -l <"$work/wanted" | tr -d ' ')" = "$n" ] || die "couldn't read every package name from apt's list"
(cd "$work/debs" && xargs apt-get "$@" download <"$work/wanted") >"$work/download.log" 2>&1 ||
	{ tail -20 "$work/download.log" >&2; die "apt-get download failed"; }
for deb in "$work"/debs/*.deb; do
	dpkg-deb -x "$deb" "$sysroot"
	dpkg-deb -W --showformat='${Package} ${Version}\n' "$deb"
done >"$work/packages.unsorted"
sort "$work/packages.unsorted" >"$work/packages"
[ "$(wc -l <"$work/packages" | tr -d ' ')" = "$n" ] || die "unpacked $(wc -l <"$work/packages") packages, expected $n"

# 4. Absolute links point inside the sysroot, relative to themselves.
find "$sysroot" -type l | while IFS= read -r link; do
	target=$(readlink "$link")
	case $target in
	/*) ln -sfn "$(realpath -m --relative-to="$(dirname "$link")" "$sysroot$target")" "$link" ;;
	esac
done

# What it was made from, inside and next to it.
{
	echo "# The $SYSROOT sysroot for $ARCH (made by scripts/make-sysroot.sh)."
	echo "SUITE=$SUITE"
	echo "ARCH=$ARCH"
	echo "MIRROR=$MIRROR"
	echo "MADE=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
	echo "GLIBC=$(sed -n 's/^libc6 //p' "$work/packages")"
} >"$sysroot/SYSROOT-INFO"
cp "$work/packages" "$sysroot/SYSROOT-PACKAGES"

name=sysroot-$SYSROOT-$ARCH
tarball=$archives/$name.tar.zst
[ -e "$tarball" ] && die "$tarball already exists"
set -- --owner=0 --group=0 --numeric-owner --sort=name
tar --version 2>/dev/null | grep -q 'GNU tar' || set --
tar -C "$sysroot" "$@" -cf - . | zstd -q -T0 -19 -o "$tarball"
(cd "$archives" && sha256sum "$name.tar.zst" >"$name.tar.zst.sha256")
cp "$work/packages" "$archives/$name.PACKAGES"
ln -sfn "$(basename "$sysroot")" "$out/sysroots/$SYSROOT-$ARCH"
say "done: $tarball ($(du -h "$tarball" | cut -f1)), unpacked in $sysroot ($(du -sh "$sysroot" | cut -f1))"
