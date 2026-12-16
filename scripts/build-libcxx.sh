#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# build-libcxx.sh <preset>: build LLVM's libc++ and libc++abi for the preset,
# static and hermetic, against its sysroot (recipes/libcxx.env). Installs into
# out/runtime/<preset>/ (include/c++/v1, lib/libc++.a with libc++abi merged
# in). Called by utils/build-script --libcxx.
#
# Hermetic: the archives' symbols are hidden and not exported from whatever
# links them, so a library built with them exports no std:: symbols and needs
# no GLIBCXX version. libc++abi uses the unwinder in the sysroot's libgcc_s.
# The sysroot has no libstdc++ to link against, so CMake's check that the C++
# compiler links a program is skipped: this build is that C++ library.
#
# Needs: clang, lld, cmake, ninja, python3, curl, xz, sha256sum.

set -eu

die() { echo "libcxx: $*" >&2; exit 1; }
say() { echo "libcxx: $*" >&2; }

root=$(cd "$(dirname "$0")/.." && pwd)
preset=${1:?usage: build-libcxx.sh <preset>}
# shellcheck disable=SC1090
. "$root/targets/$preset/target.env"
: "${ARCH:?} ${TRIPLE:?} ${SYSROOT:?}"
# shellcheck disable=SC1091
. "$root/recipes/libcxx.env"
for t in clang clang++ cmake ninja python3 curl xz sha256sum; do
	command -v "$t" >/dev/null 2>&1 || die "needs $t"
done

out=${OUTROOT:-$root/out}
sysroot=$(cd "$out/sysroots/$SYSROOT-$ARCH" 2>/dev/null && pwd -P) ||
	die "no sysroot for $preset (run scripts/fetch-sysroot.sh $preset)"
src=$out/src/llvm-project-$LLVM_VERSION
obj=$out/obj/$preset/libcxx
prefix=$out/runtime/$preset

# The LLVM source, once, checked against its SHA-256.
if [ ! -d "$src/runtimes" ]; then
	mkdir -p "$out/downloads" "$out/src"
	tarball=$out/downloads/$(basename "$LLVM_URL")
	if [ ! -f "$tarball" ]; then
		say "downloading LLVM $LLVM_VERSION"
		curl -fsSL -o "$tarball" "$LLVM_URL" || die "download failed: $LLVM_URL"
	fi
	[ "$(sha256sum "$tarball" | cut -d' ' -f1)" = "$LLVM_SHA256" ] ||
		die "$(basename "$tarball") doesn't match LLVM_SHA256 in recipes/libcxx.env"
	say "unpacking"
	xz -dc "$tarball" | tar -C "$out/src" -xf -
	mv "$out/src/llvm-project-$LLVM_VERSION.src" "$src"
fi

# FreeBSD has no IANA tzdata path libc++'s experimental tzdb knows, and
# WebKit doesn't use std::chrono time zones.
extra=
[ "${OS:-linux}" != freebsd ] || extra=-DLIBCXX_ENABLE_TIME_ZONE_DATABASE=OFF

say "configuring for $TRIPLE against $sysroot"
mkdir -p "$obj"
cmake -S "$src/runtimes" -B "$obj" -G Ninja \
	-DCMAKE_BUILD_TYPE=Release \
	-DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ \
	-DCMAKE_C_COMPILER_TARGET="$TRIPLE" -DCMAKE_CXX_COMPILER_TARGET="$TRIPLE" \
	-DCMAKE_ASM_COMPILER_TARGET="$TRIPLE" \
	-DCMAKE_SYSROOT="$sysroot" \
	-DCMAKE_CXX_COMPILER_WORKS=ON \
	-DCMAKE_EXE_LINKER_FLAGS=-fuse-ld=lld -DCMAKE_SHARED_LINKER_FLAGS=-fuse-ld=lld \
	-DCMAKE_POSITION_INDEPENDENT_CODE=ON \
	-DCMAKE_INSTALL_PREFIX="$prefix" \
	-DLLVM_ENABLE_RUNTIMES="libcxx;libcxxabi" \
	-DLIBCXX_ENABLE_SHARED=OFF -DLIBCXXABI_ENABLE_SHARED=OFF \
	-DLIBCXX_ENABLE_STATIC=ON -DLIBCXXABI_ENABLE_STATIC=ON \
	-DLIBCXX_HERMETIC_STATIC_LIBRARY=ON -DLIBCXXABI_HERMETIC_STATIC_LIBRARY=ON \
	-DLIBCXX_ENABLE_STATIC_ABI_LIBRARY=ON \
	-DLIBCXXABI_USE_LLVM_UNWINDER=OFF \
	-DLIBCXX_INCLUDE_TESTS=OFF -DLIBCXX_INCLUDE_BENCHMARKS=OFF -DLIBCXXABI_INCLUDE_TESTS=OFF \
	-DLIBCXX_HARDENING_MODE=fast $extra \
	>"$obj/configure.log" 2>&1 || { tail -30 "$obj/configure.log" >&2; die "cmake failed"; }
say "building"
ninja -C "$obj" cxx cxxabi >"$obj/build.log" 2>&1 || { tail -30 "$obj/build.log" >&2; die "build failed"; }
ninja -C "$obj" install-cxx install-cxxabi >"$obj/install.log" 2>&1 ||
	{ tail -30 "$obj/install.log" >&2; die "install failed"; }
[ -f "$prefix/lib/libc++.a" ] || die "no libc++.a installed"
say "done: $prefix/lib/libc++.a ($(du -h "$prefix/lib/libc++.a" | cut -f1))"
