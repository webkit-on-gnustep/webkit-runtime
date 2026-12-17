#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# test-runtime.sh <preset>: check the runtime built so far. Every static
# library in /opt/webkit-runtime/lib must be built for the preset's machine,
# and tests/runtime-link.c, linked against them into a shared library with
# --exclude-libs,ALL (as the engine links them), must export only its own
# function: none of the libraries' symbols. Every shared (private) library
# must be for the preset's machine, find the others through RUNPATH $ORIGIN,
# have each library it needs in its own folder or the sysroot (the OS), and
# ask for no glibc newer than the sysroot's, and need no libintl.so (the runtime
# carries its own where libc has no gettext).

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

# The private shared libraries.
# Linux: no newer glibc than the sysroot's. FreeBSD keeps old symbol
# versions in libc, so there the libraries from packages under /usr/local
# are the other place a NEEDED library may come from.
glibc= osdirs="$SYSROOT_DIR/lib/$TRIPLE $SYSROOT_DIR/usr/lib/$TRIPLE $SYSROOT_DIR/lib $SYSROOT_DIR/usr/lib" oslink=
case ${OS:-linux} in
linux) glibc=$(sed -n 's/^GLIBC=\([0-9.]*\).*/\1/p' "$SYSROOT_DIR/SYSROOT-INFO") ;;
freebsd)
	osdirs="$SYSROOT_DIR/lib $SYSROOT_DIR/usr/lib $SYSROOT_DIR/usr/local/lib"
	oslink="-L$SYSROOT_DIR/usr/local/lib -Wl,-rpath-link,$SYSROOT_DIR/usr/local/lib" ;;
esac
for so in "$lib"/lib*.so.* "$lib"/gio/modules/*.so "$lib"/gstreamer-1.0/*.so \
	"$SYSROOT_DIR$RUNTIME_PREFIX"/libexec/gstreamer-1.0/* "$SYSROOT_DIR$RUNTIME_PREFIX"/bin/gst-*; do
	[ -f "$so" ] && [ ! -L "$so" ] || continue
	b=${so#"$SYSROOT_DIR$RUNTIME_PREFIX"/}
	machine=$("$readelf" -h "$so" | sed -n 's/^ *Machine: *//p')
	case $machine in *"$want"*) ;; *) echo "test-runtime: FAIL: $b is for $machine"; failed=1; continue ;; esac
	rp=$("$readelf" -d "$so" | sed -n 's/.*R\(UN\)\{0,1\}PATH.*\[\(.*\)\]/\2/p')
	case :$rp: in
	*:\$ORIGIN:*) ;;
	*) echo "test-runtime: FAIL: $b has no RUNPATH \$ORIGIN"; failed=1 ;;
	esac
	for e in $(echo "$rp" | tr ':' ' '); do
		case $e in \$ORIGIN|\$ORIGIN/*) ;; *) echo "test-runtime: FAIL: $b has RUNPATH $e, which isn't relative to \$ORIGIN"; failed=1 ;; esac
	done
	for n in $("$readelf" -d "$so" | sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p'); do
		# libintl is the runtime's own (recipes/intl.env), linked in.
		case $n in libintl.so*) echo "test-runtime: FAIL: $b needs $n; the runtime carries its own libintl"; failed=1; continue ;; esac
		found=
		for d in "$lib" $osdirs; do
			[ -e "$d/$n" ] && { found=1; break; }
		done
		[ -n "$found" ] || { echo "test-runtime: FAIL: $b needs $n, which isn't in the runtime or the OS"; failed=1; }
	done
	if [ -z "$glibc" ]; then
		newest=$("$readelf" -VW "$so" | grep -o 'FBSD_[0-9][0-9.]*' | sort -u | tail -1)
		echo "test-runtime: $b: $machine, RUNPATH \$ORIGIN, ${newest:-no FBSD_ versions}"
		continue
	fi
	newest=$("$readelf" -VW "$so" | grep -o 'GLIBC_[0-9][0-9.]*' | sed 's/GLIBC_//' | sort -t. -k1,1n -k2,2n -u | tail -1)
	if [ -n "$newest" ] && [ "$(printf '%s\n%s\n' "$newest" "$glibc" | sort -t. -k1,1n -k2,2n | tail -1)" != "$glibc" ]; then
		echo "test-runtime: FAIL: $b needs glibc $newest, newer than $glibc"; failed=1
	else
		echo "test-runtime: $b: $machine, RUNPATH \$ORIGIN, glibc ${newest:-any}"
	fi
done

# Every recipe's LINK flags, later recipes first (they need the earlier ones).
links=$(sed 's/#.*//' "$root/recipes/ORDER" | awk 'NF { print $1 }' | sed -n '1!G;h;$p' |
	while read -r r; do (LINK=; . "$root/recipes/$r.env"; printf '%s ' "$LINK"); done)
echo "test-runtime: linking $links"
so=$(mktemp -d "${TMPDIR:-/tmp}/runtime-test.XXXXXX")/libprobe.so
# shellcheck disable=SC2086
clang --target="$TRIPLE" --sysroot="$SYSROOT_DIR" -fuse-ld=lld -shared -fPIC -O2 \
	-I"$SYSROOT_DIR$RUNTIME_PREFIX/include" -I"$SYSROOT_DIR$RUNTIME_PREFIX/include/harfbuzz" -I"$SYSROOT_DIR$RUNTIME_PREFIX/include/libxml2" \
	-I"$SYSROOT_DIR$RUNTIME_PREFIX/include/glib-2.0" -I"$SYSROOT_DIR$RUNTIME_PREFIX/include/libsoup-3.0" \
	-I"$SYSROOT_DIR$RUNTIME_PREFIX/include/gstreamer-1.0" -I"$lib/gstreamer-1.0/include" -I"$lib/glib-2.0/include" -o "$so" "$root/tests/runtime-link.c" \
	-L"$lib" $oslink -Wl,--exclude-libs,ALL $links "$out/runtime/$preset/lib/libc++.a" -lm -lpthread -ldl ||
	die "can't link the runtime's libraries into a shared library"
exported=$("$nm" -D --defined-only "$so" | awk '{ print $3 }' | grep -v -x -e runtime_probe -e _init -e _fini || true)
if [ -z "$exported" ]; then
	echo "test-runtime: linked with --exclude-libs,ALL, only runtime_probe is exported"
else
	echo "test-runtime: FAIL: exported: $(echo "$exported" | head -5 | tr '\n' ' ')"; failed=1
fi
[ "$failed" = 0 ] || exit 1
echo "test-runtime: ok"
