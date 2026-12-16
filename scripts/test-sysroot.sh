#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# test-sysroot.sh <preset>: show the preset's sysroot works. clang builds
# tests/hello.c against it for the preset's target (cross-compiling when the
# architecture differs), linking pthreads, dlopen and the OS libraries the
# engine uses, and the result must ask for no glibc newer than the sysroot's
# (Linux) or be a FreeBSD binary (FreeBSD). The program is kept as
# out/tests/hello-<preset>, to run on the target by hand.
#
# Needs: clang, lld, readelf (binutils or llvm-readelf).

set -eu

die() { echo "test-sysroot: $*" >&2; exit 1; }

root=$(cd "$(dirname "$0")/.." && pwd)
preset=${1:?usage: test-sysroot.sh <preset>}
# shellcheck disable=SC1090
. "$root/targets/$preset/target.env"
: "${TRIPLE:?} ${SYSROOT:?} ${ARCH:?}"
sysroot=${OUTROOT:-$root/out}/sysroots/$SYSROOT-$ARCH
[ -d "$sysroot/usr/include" ] || die "no sysroot at $sysroot (run utils/build-script --sysroot)"
readelf=$(command -v readelf || command -v llvm-readelf) || die "needs readelf"
glibc=$(sed -n 's/^GLIBC=\([0-9.]*\).*/\1/p' "$sysroot/SYSROOT-INFO")
release=$(sed -n 's/^RELEASE=//p' "$sysroot/SYSROOT-INFO")

mkdir -p "${OUTROOT:-$root/out}/tests"
bin=${OUTROOT:-$root/out}/tests/hello-$preset
# FreeBSD's packages live under /usr/local, which its compiler doesn't
# search by itself (ports pass these, as pkg-config does).
set --
[ -n "$release" ] && set -- -isystem "$sysroot/usr/local/include" -L"$sysroot/usr/local/lib"
clang --target="$TRIPLE" --sysroot="$sysroot" -fuse-ld=lld -O2 "$@" \
	-o "$bin" "$root/tests/hello.c" -lEGL -lfontconfig -lxkbcommon -ldl -lpthread ||
	die "clang can't build against $sysroot"

machine=$("$readelf" -h "$bin" | sed -n 's/^ *Machine: *//p')
case $preset in
*amd64) echo "$machine" | grep -q 'X86-64' || die "built for $machine, not x86-64" ;;
*arm64) echo "$machine" | grep -q 'AArch64' || die "built for $machine, not AArch64" ;;
esac
if [ -n "$release" ]; then
	"$readelf" -h "$bin" | grep -q 'OS/ABI:.*FreeBSD' || die "not a FreeBSD binary"
	"$readelf" -d "$bin" | grep -q 'libc.so.7' || die "doesn't link FreeBSD's libc.so.7"
	echo "test-sysroot: $preset: $machine, FreeBSD $release; run $bin there to see it start"
else
	newest=$("$readelf" -VW "$bin" | grep -o 'GLIBC_[0-9][0-9.]*' | sed 's/GLIBC_//' |
		sort -t. -k1,1n -k2,2n -u | tail -1)
	echo "test-sysroot: $preset: $machine, needs glibc $newest (sysroot has $glibc)"
	[ "$(printf '%s\n%s\n' "$newest" "$glibc" | sort -t. -k1,1n -k2,2n | tail -1)" = "$glibc" ] ||
		die "the binary needs glibc $newest, newer than the sysroot's $glibc"
fi
echo "test-sysroot: ok"
