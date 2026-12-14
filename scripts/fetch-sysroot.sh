#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# fetch-sysroot.sh <preset>: make sure out/sysroots/<sysroot>-<arch> exists,
# downloading the published one (the "sysroots" release) and checking its
# SHA-256 when it doesn't. utils/build-script --sysroot builds one instead.

set -eu

die() { echo "sysroot: $*" >&2; exit 1; }
say() { echo "sysroot: $*" >&2; }

root=$(cd "$(dirname "$0")/.." && pwd)
preset=${1:?usage: fetch-sysroot.sh <preset>}
# shellcheck disable=SC1090
. "$root/targets/$preset/target.env"
: "${ARCH:?} ${SYSROOT:?}"
out=${OUTROOT:-$root/out}
link=$out/sysroots/$SYSROOT-$ARCH
if [ -d "$link/usr/include" ]; then
	say "using $link"
	exit 0
fi

name=sysroot-$SYSROOT-$ARCH
url=https://github.com/webkit-on-gnustep/webkit-runtime/releases/download/sysroots/$name.tar.zst
dl=$out/downloads
mkdir -p "$dl" "$out/sysroots"
say "downloading $url"
curl -fsSL -o "$dl/$name.tar.zst" "$url" || die "download failed: $url"
curl -fsSL -o "$dl/$name.tar.zst.sha256" "$url.sha256" || die "download failed: $url.sha256"
[ "$(sha256sum "$dl/$name.tar.zst" | cut -d' ' -f1)" = "$(cut -d' ' -f1 <"$dl/$name.tar.zst.sha256")" ] ||
	die "$name.tar.zst doesn't match its .sha256"
dest=$out/sysroots/$SYSROOT-$ARCH-release
[ -e "$dest" ] && die "$dest already exists but $link isn't a sysroot"
mkdir -p "$dest"
zstd -dc <"$dl/$name.tar.zst" | tar -C "$dest" -xf -
ln -sfn "$(basename "$dest")" "$link"
say "unpacked into $dest"
