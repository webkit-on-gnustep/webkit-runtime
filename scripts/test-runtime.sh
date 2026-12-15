#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# test-runtime.sh <preset>: check the runtime built so far. Every static
# library in /opt/webkit-runtime/lib must be built for the preset's machine,
# and tests/runtime-link.c, linked against them into a shared library with
# --exclude-libs,ALL (as the engine links them), must export only its own
# function: none of the libraries' symbols.

set -eu

die() { echo "test-runtime: $*" >&2; exit 1; }

root=$(cd "$(dirname "$0")/.." && pwd)
preset=${1:?usage: test-runtime.sh <preset>}
# shellcheck disable=SC1090
. "$root/targets/$preset/target.env"
out=${OUTROOT:-$root/out}
# shellcheck disable=SC1091
. "$out/toolchains/$preset/env"
lib=$SYSROOT_DIR$RUNTIME_PREFIX/lib
readelf=$(command -v readelf || command -v llvm-readelf)
nm=$(command -v nm || command -v llvm-nm)
case $ARCH in amd64) want='X86-64' ;; arm64) want='AArch64' ;; esac

failed=0
for a in "$lib"/*.a; do
	[ -f "$a" ] || continue
	machines=$("$readelf" -h "$a" 2>/dev/null | sed -n 's/^ *Machine: *//p' | sort -u)
	case $machines in
	*"$want"*) echo "test-runtime: $(basename "$a"): $machines" ;;
	*) echo "test-runtime: FAIL: $(basename "$a") is for $machines"; failed=1 ;;
	esac
done

# Every recipe's LINK flags, later recipes first (they need the earlier ones).
links=$(sed 's/#.*//' "$root/recipes/ORDER" | awk 'NF { print $1 }' | sed -n '1!G;h;$p' |
	while read -r r; do (LINK=; . "$root/recipes/$r.env"; printf '%s ' "$LINK"); done)
echo "test-runtime: linking $links"
so=$(mktemp -d "${TMPDIR:-/tmp}/runtime-test.XXXXXX")/libprobe.so
# shellcheck disable=SC2086
clang --target="$TRIPLE" --sysroot="$SYSROOT_DIR" -fuse-ld=lld -shared -fPIC -O2 \
	-I"$SYSROOT_DIR$RUNTIME_PREFIX/include" -I"$SYSROOT_DIR$RUNTIME_PREFIX/include/harfbuzz" -I"$SYSROOT_DIR$RUNTIME_PREFIX/include/libxml2" -o "$so" "$root/tests/runtime-link.c" \
	-L"$lib" -Wl,--exclude-libs,ALL $links "$out/runtime/$preset/lib/libc++.a" -lm -lpthread -ldl ||
	die "can't link the runtime's libraries into a shared library"
exported=$("$nm" -D --defined-only "$so" | awk '{ print $3 }' | grep -v -x -e runtime_probe -e _init -e _fini || true)
if [ -z "$exported" ]; then
	echo "test-runtime: linked with --exclude-libs,ALL, only runtime_probe is exported"
else
	echo "test-runtime: FAIL: exported: $(echo "$exported" | head -5 | tr '\n' ' ')"; failed=1
fi
[ "$failed" = 0 ] || exit 1
echo "test-runtime: ok"
