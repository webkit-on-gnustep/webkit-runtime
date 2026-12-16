#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# test-libcxx.sh <preset>: show the runtime's libc++ works and stays hidden.
# Builds tests/hello.cpp (C++23, exceptions, threads) against it for the
# preset's target, as a program and as a shared library. Both must need no
# libstdc++ or GLIBCXX version and no glibc newer than the sysroot's, and the
# library must export no std:: symbols.
#
# Needs: clang++, lld, readelf, nm (binutils or llvm-).

set -eu

die() { echo "test-libcxx: $*" >&2; exit 1; }

root=$(cd "$(dirname "$0")/.." && pwd)
preset=${1:?usage: test-libcxx.sh <preset>}
# shellcheck disable=SC1090
. "$root/targets/$preset/target.env"
out=${OUTROOT:-$root/out}
sysroot=$(cd "$out/sysroots/$SYSROOT-$ARCH" && pwd -P)
prefix=$out/runtime/$preset
[ -f "$prefix/lib/libc++.a" ] || die "no libc++ for $preset (run utils/build-script --libcxx)"
readelf=$(command -v readelf || command -v llvm-readelf)
nm=$(command -v nm || command -v llvm-nm)
# Linux: the program may need no newer glibc than the sysroot's. FreeBSD
# keeps old symbol versions in libc forever, so linking against 15.1's libc
# is the whole check there.
glibc=
[ "${OS:-linux}" != linux ] || glibc=$(sed -n 's/^GLIBC=\([0-9.]*\).*/\1/p' "$sysroot/SYSROOT-INFO")

work=$(mktemp -d "${TMPDIR:-/tmp}/libcxx-test.XXXXXX")
set -- --target="$TRIPLE" --sysroot="$sysroot" -fuse-ld=lld -std=c++23 -O2 \
	-nostdinc++ -isystem "$prefix/include/c++/v1" -stdlib=libc++ -L"$prefix/lib" \
	-Wl,--exclude-libs,ALL
clang++ "$@" -o "$work/hello" "$root/tests/hello.cpp" -lpthread || die "can't build the program"
# The library is built like WebKit's: hidden by default. Templates it
# instantiates (std::vector's, say) are then its own hidden code, so anything
# std:: it exports could only come from libc++.a itself.
clang++ "$@" -shared -fPIC -fvisibility=hidden -fvisibility-inlines-hidden -DHELLO_LIBRARY \
	-o "$work/libhello.so" "$root/tests/hello.cpp" || die "can't build the library"

failed=0
for f in "$work/hello" "$work/libhello.so"; do
	n=$(basename "$f")
	if "$readelf" -dW "$f" | grep -q 'NEEDED.*libstdc++\|NEEDED.*libc++'; then
		echo "test-libcxx: FAIL: $n links a shared C++ library"; failed=1
	fi
	if "$readelf" -VW "$f" | grep -q 'GLIBCXX\|CXXABI'; then
		echo "test-libcxx: FAIL: $n needs GLIBCXX/CXXABI versions"; failed=1
	fi
	if [ -n "$glibc" ]; then
		newest=$("$readelf" -VW "$f" | grep -o 'GLIBC_[0-9][0-9.]*' | sed 's/GLIBC_//' | sort -t. -k1,1n -k2,2n -u | tail -1)
		if [ "$(printf '%s\n%s\n' "$newest" "$glibc" | sort -t. -k1,1n -k2,2n | tail -1)" != "$glibc" ]; then
			echo "test-libcxx: FAIL: $n needs glibc $newest, newer than $glibc"; failed=1
		fi
		echo "test-libcxx: $n: needs glibc $newest, $(du -h "$f" | cut -f1)"
	else
		newest=$("$readelf" -VW "$f" | grep -o 'FBSD_[0-9][0-9.]*' | sort -u | tail -1)
		echo "test-libcxx: $n: needs ${newest:-no FBSD_ versions}, $(du -h "$f" | cut -f1)"
	fi
done
exported=$("$nm" -D --defined-only "$work/libhello.so" | grep -c ' _ZN\?St\| _ZNKSt\| _ZTISt\| __cxa_' || true)
"$nm" -D --defined-only "$work/libhello.so" | grep -q ' hello_count$' ||
	{ echo "test-libcxx: FAIL: libhello.so doesn't export hello_count"; failed=1; }
if [ "$exported" = 0 ]; then
	echo "test-libcxx: libhello.so exports no std:: or C++ ABI symbols"
else
	echo "test-libcxx: FAIL: libhello.so exports $exported std::/ABI symbols"; failed=1
fi
[ "$failed" = 0 ] || exit 1
# Keep the two for a run on the target itself (KEEP=1).
[ -z "${KEEP:-}" ] || { cp "$work/hello" "$work/libhello.so" "$out/" && echo "test-libcxx: kept in $out"; }
echo "test-libcxx: ok"
