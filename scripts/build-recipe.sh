#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# build-recipe.sh <preset> <name>: build recipes/<name>.env for the preset
# and install it into the build root (the sysroot) at /opt/webkit-runtime.
# Called by utils/build-script --runtime, in recipes/ORDER.
#
# A recipe names its source (URL, SHA256), its build system (cmake, meson or
# autotools: a configure script with --host),
# an optional SUBDIR holding the build files, and OPTIONS. Libraries are
# built static unless the recipe sets SHARED=1 (meson or cmake only): then
# they are shared, find each other through RUNPATH $ORIGIN (plus RPATH, for
# a library installed deeper, such as a GIO module), and the static
# libraries they link stay hidden inside them (--exclude-libs,ALL). A recipe
# already installed at the same version (and recipe contents) is skipped.
#
# A recipe whose code is in this repository names its folder in SOURCE
# instead of URL and SHA256. ONLY_OS limits a recipe to one OS (freebsd or
# linux); other builds skip it.
#
# PATCHES (and FREEBSD_PATCHES, for FreeBSD builds only) name patch files in
# patches/<NAME>/, applied in that order with git apply when the source is
# unpacked. Each says where it came from in an Origin: line.

set -eu

die() { echo "recipe: $*" >&2; exit 1; }
say() { echo "recipe: $*" >&2; }

root=$(cd "$(dirname "$0")/.." && pwd)
preset=${1:?usage: build-recipe.sh <preset> <name>}
name=${2:?usage: build-recipe.sh <preset> <name>}
recipe=$root/recipes/$name.env
[ -f "$recipe" ] || die "no recipes/$name.env"
NAME= VERSION= URL= SHA256= SOURCE= ONLY_OS= BUILD= SUBDIR= OPTIONS= CPPFLAGS= LINK= SCRIPT= CXX_LINK= SHARED= RPATH= WRAPS= FREEBSD_OPTIONS= PATCHES= FREEBSD_PATCHES=
# shellcheck disable=SC1090
. "$recipe"
: "${NAME:?} ${VERSION:?} ${BUILD:?}"
[ -n "$SOURCE" ] || : "${URL:?} ${SHA256:?}"
out=${OUTROOT:-$root/out}
# shellcheck disable=SC1090
. "$root/targets/$preset/target.env"
: "${TRIPLE:?} ${ARCH:?}"
if [ -n "$ONLY_OS" ] && [ "$ONLY_OS" != "${OS:-linux}" ]; then
	say "$NAME: only for $ONLY_OS, not ${OS:-linux}"
	exit 0
fi

"$root/scripts/toolchain.sh" "$preset"
tc=$out/toolchains/$preset
# shellcheck disable=SC1091
. "$tc/env"

# The patches this build takes, checked to exist and to say where they're from.
[ "${OS:-linux}" != freebsd ] || PATCHES="$PATCHES $FREEBSD_PATCHES"
patches=
for p in $PATCHES; do
	f=$root/patches/$NAME/$p
	[ -f "$f" ] || die "recipes/$name.env names patches/$NAME/$p, which isn't there"
	grep -q '^Origin:' "$f" || die "patches/$NAME/$p has no Origin: line"
	patches="$patches $f"
done

stamp=$SYSROOT_DIR$RUNTIME_PREFIX/.recipes/$NAME
sources=
[ -z "$SOURCE" ] || sources=$(find "$root/$SOURCE" -type f | LC_ALL=C sort)
# shellcheck disable=SC2086
want=$(cat "$recipe" ${SCRIPT:+"$root/recipes/$SCRIPT"} "$0" $patches $sources | cksum)	# the recipe, its script, its patches or own source, and how recipes are built
if [ -f "$stamp" ] && [ "$(cat "$stamp")" = "$want" ]; then
	say "$NAME $VERSION: already built"
	exit 0
fi

# The source, once, checked against its SHA-256 (or this repository's own).
mkdir -p "$out/downloads" "$out/src"
if [ -n "$SOURCE" ]; then
	[ -d "$root/$SOURCE" ] || die "recipes/$name.env names $SOURCE, which isn't there"
	src=$root/$SOURCE
else
	tarball=$out/downloads/$NAME-$VERSION-$(basename "$URL")
	if [ ! -f "$tarball" ]; then
		say "$NAME $VERSION: downloading"
		curl -fsSL -o "$tarball" "$URL" || die "download failed: $URL"
	fi
	[ "$(sha256sum "$tarball" | cut -d' ' -f1)" = "$SHA256" ] || die "$(basename "$tarball") doesn't match recipes/$name.env"
	src=$out/src/$NAME-$VERSION
	# A patched source is unpacked on its own, named after its patches.
	# shellcheck disable=SC2086
	[ -z "$patches" ] || src=$src-p$(cat $patches | cksum | cut -d' ' -f1)
	if [ ! -d "$src" ]; then
		tmp=$out/src/.unpack-$NAME-$$
		mkdir -p "$tmp"
		case $tarball in
		*.tar.xz) xz -dc "$tarball" | tar -C "$tmp" -xf - ;;
		*.tar.gz|*.tgz) gzip -dc "$tarball" | tar -C "$tmp" -xf - ;;
		*.tar.bz2) bzip2 -dc "$tarball" | tar -C "$tmp" -xf - ;;
		*) die "don't know how to unpack $(basename "$tarball")" ;;
		esac
		top=$(ls -A "$tmp")
		[ "$(printf '%s\n' "$top" | grep -c .)" = 1 ] || die "$(basename "$tarball") doesn't have one top folder"
		for p in $patches; do
			say "$NAME $VERSION: patch $(basename "$p")"
			(cd "$tmp/$top" && git apply -p1 "$p") || die "patches/$NAME/$(basename "$p") doesn't apply"
		done
		mv "$tmp/$top" "$src"
		rmdir "$tmp"
	fi
fi

# Options only for FreeBSD builds (FREEBSD_OPTIONS), after the others.
[ "${OS:-linux}" != freebsd ] || OPTIONS="$OPTIONS $FREEBSD_OPTIONS"

# Meson subprojects the recipe may need (WRAPS="file|url|sha256 ..."): put
# in the source's subprojects/packagecache, checked, so meson uses them
# without downloading anything itself (wrap_mode=nodownload).
for w in $WRAPS; do
	f=${w%%|*} rest=${w#*|}
	u=${rest%|*} h=${rest##*|}
	dl=$out/downloads/$f
	if [ ! -f "$dl" ]; then
		say "$NAME: downloading $f"
		curl -fsSL -o "$dl" "$u" || die "download failed: $u"
	fi
	[ "$(sha256sum "$dl" | cut -d' ' -f1)" = "$h" ] || die "$f doesn't match recipes/$name.env"
	mkdir -p "$src/subprojects/packagecache"
	cp "$dl" "$src/subprojects/packagecache/$f"
done

obj=$out/obj/$preset/$NAME
[ -e "$obj" ] && obj=$obj-$(date -u +%Y%m%d%H%M%S)
mkdir -p "$obj"
log=$obj/build.log
# To find the .pc files this recipe installs: meson, autotools and scripts
# install them fresh (newer than this), and cmake, which keeps the source's
# timestamps, lists them in its install_manifest.txt.
touch "$obj/.started"
say "$NAME $VERSION: building for $preset ($BUILD${SHARED:+, shared})"

# Building for FreeBSD is always a cross build (the build host is Linux), so
# autoconf must not try to run what it compiles: under the Linux ABI, a
# FreeBSD program started from a Linux program can hang or restart the
# machine (nextbsd/nextbsd#970), and on a CI host it can't run at all.
build=
[ "${OS:-linux}" != freebsd ] || build=--build=$(clang -dumpmachine)

# Shared libraries: their own link flags. The single quotes keep $ORIGIN for
# the dynamic linker; meson and cmake escape it for ninja and the shell.
meson_lib=-Ddefault_library=static meson_extra= cmake_lib=-DBUILD_SHARED_LIBS=OFF
if [ -n "$SHARED" ]; then
	case $BUILD in
	meson)
		meson_lib=-Ddefault_library=shared
		meson_extra="--cross-file $obj/shared.cross"
		# A second cross file overrides the link arguments of the first.
		{
			echo '[built-in options]'
			sed -n '/^c\(pp\)\{0,1\}_link_args/s|\]$|, '"'"'-Wl,--exclude-libs,ALL'"'"', '"'"'-Wl,--enable-new-dtags'"'"', '"'"'-Wl,-rpath,$ORIGIN'"${RPATH:+:$RPATH}'"']|p' "$tc/meson.cross"
		} >"$obj/shared.cross" ;;
	cmake)
		cmake_lib="-DBUILD_SHARED_LIBS=ON -DCMAKE_INSTALL_RPATH=\$ORIGIN${RPATH:+;$RPATH} -DCMAKE_SHARED_LINKER_FLAGS=-Wl,--exclude-libs,ALL" ;;
	*) die "recipes/$name.env: SHARED=1 needs BUILD=meson or cmake" ;;
	esac
fi
# shellcheck disable=SC2086
case $BUILD in
cmake)
	{
		cmake -S "$src/${SUBDIR:-.}" -B "$obj" -G Ninja \
			-DCMAKE_TOOLCHAIN_FILE="$tc/cmake.toolchain" -DCMAKE_BUILD_TYPE=Release \
			-DCMAKE_INSTALL_PREFIX="$RUNTIME_PREFIX" -DCMAKE_INSTALL_LIBDIR=lib \
			$cmake_lib $OPTIONS &&
		ninja -C "$obj" &&
		DESTDIR=$SYSROOT_DIR ninja -C "$obj" install
	} >"$log" 2>&1 ;;
meson)
	{
		meson setup "$obj" "$src/${SUBDIR:-.}" --cross-file "$tc/meson.cross" $meson_extra \
			--prefix "$RUNTIME_PREFIX" --libdir lib --buildtype release \
			$meson_lib -Dwrap_mode=nodownload $OPTIONS &&
		ninja -C "$obj" &&
		DESTDIR=$SYSROOT_DIR meson install -C "$obj" --no-rebuild
	} >"$log" 2>&1 ;;
autotools)
	# shellcheck disable=SC1091
	. "$tc/env"
	{
		cd "$obj" &&
		CC="clang --target=$TRIPLE --sysroot=$SYSROOT_DIR" \
		CXX="clang++ --target=$TRIPLE --sysroot=$SYSROOT_DIR" \
		AR=llvm-ar RANLIB=llvm-ranlib \
		CFLAGS="-O2 -fPIC -fvisibility=hidden" CPPFLAGS="${CPPFLAGS:-}" \
		LDFLAGS="-fuse-ld=lld" \
		"$src/${SUBDIR:-.}/configure" --host="$TRIPLE" $build --prefix="$RUNTIME_PREFIX" --libdir="$RUNTIME_PREFIX/lib" $OPTIONS &&
		make -j"$(nproc 2>/dev/null || echo 4)" &&
		make DESTDIR="$SYSROOT_DIR" install
	} >"$log" 2>&1 ;;
script)
	{
		src=$src obj=$obj OUT=$out VERSION=$VERSION OS=${OS:-linux} ARCH=$ARCH TRIPLE=$TRIPLE \
		SYSROOT_DIR=$SYSROOT_DIR RUNTIME_PREFIX=$RUNTIME_PREFIX LIBCXX=$out/runtime/$preset \
		"$root/recipes/${SCRIPT:?}"
	} >"$log" 2>&1 ;;
*) die "recipes/$name.env: unknown BUILD=$BUILD" ;;
esac || { tail -40 "$log" >&2; die "$NAME failed (see $log)"; }

# A static library needs its private dependencies (Libs.private: -lm and the
# like; Requires.private: other libraries) wherever it is linked, and meson
# doesn't use them when linking one into a shared library. So in the .pc
# files this recipe installed, they become part of Libs and Requires.
merge() {	# merge <pc> <field>: <field>.private joins <field> (added if missing)
	priv=$(sed -n "s/^$2\\.private:[[:space:]]*//p" "$1" | tr '\n' ' ')
	priv=${priv% }
	[ -n "$priv" ] || return 0
	if grep -q "^$2:" "$1"; then
		sed -e "/^$2\\.private:/d" -e "s|^$2:\\(.*\\)\$|$2:\\1 $priv|" "$1"
	else
		sed -e "s|^$2\\.private:.*|$2: $priv|" "$1"
	fi >"$1.new" && mv "$1.new" "$1"
	say "$NAME: $(basename "$1"): $2.private merged into $2"
}
if [ -z "$SHARED" ]; then
	{
		find "$SYSROOT_DIR$RUNTIME_PREFIX/lib/pkgconfig" "$SYSROOT_DIR$RUNTIME_PREFIX/share/pkgconfig" \
			-name '*.pc' -newer "$obj/.started" 2>/dev/null || :	# share/pkgconfig may not exist
		[ -f "$obj/install_manifest.txt" ] && grep '\.pc$' "$obj/install_manifest.txt" || :
	} | while read -r pc; do
		# cmake's manifest leaves out DESTDIR (the sysroot).
		[ -f "$pc" ] || pc=$SYSROOT_DIR$pc
		[ -f "$pc" ] && echo "$pc"
	done | sort -u | while read -r pc; do
		merge "$pc" Libs
		merge "$pc" Requires
	done
fi

mkdir -p "$(dirname "$stamp")"
printf '%s\n' "$want" >"$stamp"
say "$NAME $VERSION: installed into $SYSROOT_DIR$RUNTIME_PREFIX"
