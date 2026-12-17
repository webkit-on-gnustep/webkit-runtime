#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# archive-runtime.sh <preset>: pack what utils/build-script --runtime built
# into out/archives/runtime-<preset>.tar.zst (and .sha256): the runtime as
# installed in the sysroot (opt/webkit-runtime) and the static libc++
# (libcxx/). RUNTIME-INFO names the sysroot it was built against and every
# recipe's version. The engine's build unpacks it into that sysroot.

set -eu

die() { echo "archive-runtime: $*" >&2; exit 1; }

root=$(cd "$(dirname "$0")/.." && pwd)
preset=${1:?usage: archive-runtime.sh <preset>}
# shellcheck disable=SC1090
. "$root/targets/$preset/target.env"
: "${ARCH:?} ${SYSROOT:?}"
out=${OUTROOT:-$root/out}
sysroot=$(cd "$out/sysroots/$SYSROOT-$ARCH" 2>/dev/null && pwd -P) || die "no sysroot for $preset"
[ -d "$sysroot/opt/webkit-runtime/lib" ] || die "no runtime in $sysroot (utils/build-script --runtime)"
[ -f "$out/runtime/$preset/lib/libc++.a" ] || die "no libc++ for $preset"

stage=$out/archives/.runtime-$preset-$$
mkdir -p "$stage/opt" "$out/archives"
cp -a "$sysroot/opt/webkit-runtime" "$stage/opt/"
cp -a "$out/runtime/$preset" "$stage/libcxx"
{
	echo "PRESET=$preset"
	echo "ARCH=$ARCH"
	echo "SYSROOT=$SYSROOT-$ARCH"
	sed -n 's/^\(SUITE\|MADE\|GLIBC\|RELEASE\|OSRELDATE\)=/SYSROOT_\1=/p' "$sysroot/SYSROOT-INFO"
	# In a CI container git, running as root, refuses a checkout it doesn't own
	# unless told it's safe; GITHUB_SHA is the same commit if that fails.
	echo "COMMIT=$(git -c safe.directory="$root" -C "$root" rev-parse HEAD 2>/dev/null || echo "${GITHUB_SHA:-unknown}")"
	echo "# recipe version"
	(. "$root/recipes/libcxx.env"; echo "libcxx $LLVM_VERSION")
	sed 's/#.*//' "$root/recipes/ORDER" | awk 'NF { print $1 }' |
		while read -r r; do (VERSION= ONLY_OS=; . "$root/recipes/$r.env"; if [ -z "$ONLY_OS" ] || [ "$ONLY_OS" = "${OS:-linux}" ]; then echo "$r $VERSION"; fi); done
} >"$stage/RUNTIME-INFO"

name=runtime-$preset
tar -C "$stage" -cf - opt libcxx RUNTIME-INFO | zstd -q -19 -T0 >"$out/archives/$name.tar.zst"
(cd "$out/archives" && sha256sum "$name.tar.zst" >"$name.tar.zst.sha256")
cp "$stage/RUNTIME-INFO" "$out/archives/$name.RUNTIME-INFO"
mv "$stage" "$out/archives/.done-runtime-$preset-$(date -u +%Y%m%d%H%M%S)"
echo "archive-runtime: $out/archives/$name.tar.zst ($(du -h "$out/archives/$name.tar.zst" | cut -f1))"
