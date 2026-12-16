#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# make-sysroot-freebsd.sh <preset>: build a FreeBSD sysroot (sysroots/<name>
# with KIND=freebsd) for the preset's architecture and pack it as
# out/archives/sysroot-<name>-<arch>.tar.zst. make-sysroot.sh hands FreeBSD
# presets to it. Runs on Linux (or any system with the tools below); nothing
# is installed and no FreeBSD tool is needed:
#   1. base.txz of the release, checked against its pinned SHA-256; only
#      what building against it needs is unpacked (lib, usr/lib, usr/include,
#      usr/libdata, and pkg's trusted keys);
#   2. pkg's package index for the release's package set, its signature
#      checked with the key base.txz trusts, the way pkg's "fingerprints"
#      method does: the .pub's SHA-256 must be a trusted fingerprint, and the
#      signature is over the index's SHA-256 written in hex;
#   3. the listed packages and what they depend on, each checked against
#      the SHA-256 in the index, unpacked into the sysroot;
#   4. absolute symbolic links are made relative, so they point inside the
#      sysroot wherever it is unpacked.
#
# Needs: curl, sha256sum, tar (xz and zstd), zstd, jq, openssl, GNU realpath.
# Each run writes a new folder; nothing is deleted.

set -eu

die() { echo "sysroot: $*" >&2; exit 1; }
say() { echo "sysroot: $*" >&2; }

root=$(cd "$(dirname "$0")/.." && pwd)
preset=${1:?usage: make-sysroot-freebsd.sh <preset>}
tdir=$root/targets/$preset
[ -f "$tdir/target.env" ] || die "no targets/$preset"
# shellcheck disable=SC1090
. "$tdir/target.env"
: "${ARCH:?} ${SYSROOT:?} ${FREEBSD_PLATFORM:?} ${FREEBSD_ABI:?}"
# shellcheck disable=SC1090
. "$root/sysroots/$SYSROOT.env"
list=$root/sysroots/$SYSROOT.list
[ -f "$list" ] || die "no sysroots/$SYSROOT.list"
for t in curl sha256sum tar zstd xz jq openssl realpath; do
	command -v "$t" >/dev/null 2>&1 || die "needs $t"
done
want_base=$(eval "echo \${BASE_SHA256_$ARCH:-}")
[ -n "$want_base" ] || die "sysroots/$SYSROOT.env pins no BASE_SHA256_$ARCH"

out=${OUTROOT:-$root/out}
stamp=$(date -u +%Y%m%d-%H%M%S)
work=$out/sysroot-work/$SYSROOT-$ARCH-$stamp
sysroot=$out/sysroots/$SYSROOT-$ARCH-$stamp
archives=$out/archives
mkdir -p "$work/pkgs" "$sysroot" "$archives"

# 1. The base system.
url=$RELEASES/$FREEBSD_PLATFORM/$RELEASE/base.txz
say "base: $url"
curl -fsSL -o "$work/base.txz" "$url" || die "can't download $url"
[ "$(sha256sum "$work/base.txz" | cut -d' ' -f1)" = "$want_base" ] ||
	die "base.txz doesn't match BASE_SHA256_$ARCH in sysroots/$SYSROOT.env"
tar -C "$sysroot" -xJf "$work/base.txz" ./lib ./usr/lib ./usr/include ./usr/libdata \
	./usr/share/keys/pkg ||
	die "can't unpack base.txz"

# 2. The package index, checked with the key base.txz trusts.
repo=$PKG_MIRROR/$FREEBSD_ABI/$PKG_SET
say "packages: $repo"
curl -fsSL -o "$work/packagesite.pkg" "$repo/packagesite.pkg" || die "can't download $repo/packagesite.pkg"
mkdir -p "$work/index"
tar -C "$work/index" -xf "$work/packagesite.pkg" || die "can't unpack packagesite.pkg"
idx=$work/index/packagesite.yaml
for f in "$idx" "$idx.pub" "$idx.sig"; do [ -f "$f" ] || die "packagesite.pkg has no $(basename "$f")"; done
fp=$(sha256sum "$idx.pub" | cut -d' ' -f1)
grep -qs "fingerprint: \"$fp\"" "$sysroot"/usr/share/keys/pkg/trusted/* ||
	die "the package index is signed with a key FreeBSD $RELEASE doesn't trust ($fp)"
printf '%s' "$(sha256sum "$idx" | cut -d' ' -f1)" >"$work/index/hash"
openssl dgst -sha256 -verify "$idx.pub" -signature "$idx.sig" "$work/index/hash" >/dev/null ||
	die "the package index's signature doesn't verify"
say "index signed with trusted key $fp"

# 3. The packages and what they depend on: name, version, SHA-256, path.
names=$(sed 's/#.*//' "$list" | awk 'NF { print $1 }' | tr '\n' ' ')
jq -r -s --arg list "$names" '
	(map({(.name): .}) | add) as $p
	| {seen: {}, todo: ($list | split(" ") | map(select(length > 0)))}
	| until(.todo | length == 0;
		.todo[0] as $n
		| if .seen[$n] then .todo |= .[1:]
		  else (if $p[$n] == null then error("no package " + $n) else . end)
		  | .seen[$n] = true
		  | .todo = .todo[1:] + (($p[$n].deps // {}) | keys)
		  end)
	| .seen | keys[] as $n | $p[$n]
	| "\(.name) \(.version) \(.sum) \(.repopath)"' "$idx" >"$work/wanted" ||
	die "can't resolve sysroots/$SYSROOT.list against the package index"
n=$(wc -l <"$work/wanted" | tr -d ' ')
[ "$n" -gt 0 ] || die "resolved no packages"
say "$n packages"
while read -r name version sum path; do
	file=$work/pkgs/$(basename "$path")
	curl -fsSL -o "$file" "$repo/$path" || die "can't download $name ($repo/$path)"
	[ "$(sha256sum "$file" | cut -d' ' -f1)" = "$sum" ] || die "$name doesn't match the index"
	# Files are stored with their absolute paths; pkg's own metadata is left out.
	tar -C "$sysroot" -xf "$file" --exclude '+*' || die "can't unpack $name"
	echo "$name $version"
done <"$work/wanted" | sort >"$work/packages"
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
	echo "# The $SYSROOT sysroot for $ARCH (made by scripts/make-sysroot-freebsd.sh)."
	echo "RELEASE=$RELEASE"
	echo "ARCH=$ARCH"
	echo "ABI=$FREEBSD_ABI"
	echo "PKG_SET=$PKG_SET"
	echo "MADE=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
	echo "OSRELDATE=$(sed -n 's/^#define[[:space:]]*__FreeBSD_version[[:space:]]*\([0-9]*\).*/\1/p' "$sysroot/usr/include/sys/param.h")"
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
