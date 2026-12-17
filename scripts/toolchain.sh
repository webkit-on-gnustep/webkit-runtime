#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# toolchain.sh <preset>: write the cross-build files every recipe uses into
# out/toolchains/<preset>/: a CMake toolchain file, a meson cross file and a
# shell environment (pkg-config). Called by scripts/build-recipe.sh.
#
# One build root: the preset's sysroot, with the runtime installed inside it
# at /opt/webkit-runtime (DESTDIR=sysroot). One pkg-config setup with
# PKG_CONFIG_SYSROOT_DIR then finds the OS's libraries (/usr) and ours alike.
# C and C++ are built by clang for the preset's triple, PIC, with hidden
# symbols by default; C++ uses the runtime's hermetic libc++; lld links.

set -eu

die() { echo "toolchain: $*" >&2; exit 1; }

root=$(cd "$(dirname "$0")/.." && pwd)
preset=${1:?usage: toolchain.sh <preset>}
# shellcheck disable=SC1090
. "$root/targets/$preset/target.env"
: "${ARCH:?} ${TRIPLE:?} ${SYSROOT:?}"
out=${OUTROOT:-$root/out}
sysroot=$(cd "$out/sysroots/$SYSROOT-$ARCH" 2>/dev/null && pwd -P) || die "no sysroot for $preset"
libcxx=$out/runtime/$preset
[ -f "$libcxx/lib/libc++.a" ] || die "no libc++ for $preset (utils/build-script --libcxx)"
prefix=/opt/webkit-runtime
case $ARCH in
amd64) cpu=x86_64 ;;
arm64) cpu=aarch64 ;;
*) die "unknown ARCH $ARCH" ;;
esac
dir=$out/toolchains/$preset
mkdir -p "$dir"

cflags="-fPIC -fvisibility=hidden"
# -stdlib=libc++ only matters when linking. Meson's compile checks treat an
# unused argument as an error, so its cross file passes it to the link only.
cxxincs="$cflags -nostdinc++ -isystem $libcxx/include/c++/v1"
cxxflags="$cxxincs -stdlib=libc++"
ldflags="-fuse-ld=lld -L$libcxx/lib"
pcdirs="$sysroot$prefix/lib/pkgconfig:$sysroot$prefix/share/pkgconfig"
case ${OS:-linux} in
linux)
	system=Linux mesonsys=linux
	pcdirs="$pcdirs:$sysroot/usr/lib/$TRIPLE/pkgconfig:$sysroot/usr/share/pkgconfig:$sysroot/usr/lib/pkgconfig"
	;;
freebsd)
	# FreeBSD keeps .pc files in libdata, and the OS libraries that come
	# from packages (Mesa, Fontconfig, ...) under /usr/local. It is searched
	# after everything else, as /usr is on Linux: not every .pc file names
	# it (GStreamer's GL plugin includes GLES3/gl3.h without one), and lld
	# needs it for those libraries' own dependencies.
	system=FreeBSD mesonsys=freebsd
	pcdirs="$pcdirs:$sysroot/usr/libdata/pkgconfig:$sysroot/usr/local/libdata/pkgconfig"
	# The runtime's own headers and libraries come before /usr/local's, so
	# a library the runtime carries (its libintl, recipes/intl.env) is the
	# one found, not the OS package's.
	late="-idirafter $sysroot/usr/local/include"
	own="-I$sysroot$prefix/include"
	cflags="$cflags $own $late" cxxincs="$cxxincs $own $late" cxxflags="$cxxflags $own $late"
	ldflags="$ldflags -L$sysroot$prefix/lib -L$sysroot/usr/local/lib -Wl,-rpath-link,$sysroot/usr/local/lib"
	;;
*) die "unknown OS $OS" ;;
esac

cat >"$dir/cmake.toolchain" <<EOF
# Written by scripts/toolchain.sh for $preset.
set(CMAKE_SYSTEM_NAME $system)
set(CMAKE_SYSTEM_PROCESSOR $cpu)
set(CMAKE_SYSROOT "$sysroot")
set(CMAKE_C_COMPILER clang)
set(CMAKE_CXX_COMPILER clang++)
set(CMAKE_ASM_COMPILER clang)
set(CMAKE_C_COMPILER_TARGET $TRIPLE)
set(CMAKE_CXX_COMPILER_TARGET $TRIPLE)
set(CMAKE_ASM_COMPILER_TARGET $TRIPLE)
set(CMAKE_AR llvm-ar)
set(CMAKE_RANLIB llvm-ranlib)
set(CMAKE_C_FLAGS_INIT "$cflags")
set(CMAKE_CXX_FLAGS_INIT "$cxxflags")
set(CMAKE_EXE_LINKER_FLAGS_INIT "$ldflags")
set(CMAKE_SHARED_LINKER_FLAGS_INIT "$ldflags")
set(CMAKE_MODULE_LINKER_FLAGS_INIT "$ldflags")
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
set(CMAKE_FIND_ROOT_PATH "$sysroot$prefix" "$sysroot")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
EOF

q() { printf "'%s'" "$1"; }
list() {	# list <flags>: meson array of words
	first=1; printf '['
	for w in $1; do
		[ "$first" = 1 ] || printf ', '
		q "$w"; first=0
	done
	printf ']'
}
cat >"$dir/meson.cross" <<EOF
# Written by scripts/toolchain.sh for $preset.
[binaries]
c = ['clang', '--target=$TRIPLE', '--sysroot=$sysroot']
cpp = ['clang++', '--target=$TRIPLE', '--sysroot=$sysroot']
ar = 'llvm-ar'
ranlib = 'llvm-ranlib'
strip = 'llvm-strip'
pkg-config = 'pkg-config'

[built-in options]
c_args = $(list "$cflags")
cpp_args = $(list "$cxxincs")
c_link_args = $(list "$ldflags")
cpp_link_args = $(list "$ldflags -stdlib=libc++")

[properties]
sys_root = '$sysroot'
pkg_config_libdir = '$pcdirs'

[host_machine]
system = '$mesonsys'
cpu_family = '$cpu'
cpu = '$cpu'
endian = 'little'
EOF

cat >"$dir/env" <<EOF
# Written by scripts/toolchain.sh for $preset; sourced by build-recipe.sh.
SYSROOT_DIR='$sysroot'
RUNTIME_PREFIX='$prefix'
PKG_CONFIG_SYSROOT_DIR='$sysroot'
PKG_CONFIG_LIBDIR='$pcdirs'
export PKG_CONFIG_SYSROOT_DIR PKG_CONFIG_LIBDIR
EOF
