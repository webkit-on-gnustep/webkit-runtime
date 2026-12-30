#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# test-media.sh <preset>: check the runtime has the FFmpeg the engine's media
# is built on (its libav media player, Web Audio, capture and WebRTC): the
# libraries it links, and the demuxers and decoders it plays with, AV1
# through dav1d among them. No GStreamer: the runtime carries none.
#
# The demuxers and decoders are checked in the configuration FFmpeg was
# built with, so every preset is checked wherever it is built; where this
# machine can run the preset's programs, tests/media-decoders.c also looks
# each one up through FFmpeg's API, as the engine does.

set -eu

die() { echo "test-media: $*" >&2; exit 1; }

root=$(cd "$(dirname "$0")/.." && pwd)
preset=${1:?usage: test-media.sh <preset>}
# shellcheck disable=SC1090
. "$root/targets/$preset/target.env"
out=${OUTROOT:-$root/out}
# shellcheck disable=SC1091
. "$out/toolchains/$preset/env"
prefix=$SYSROOT_DIR$RUNTIME_PREFIX
lib=$prefix/lib

failed=0
# Library -- what the engine uses it for.
while read -r l why; do
	[ -n "$l" ] || continue
	if ls "$lib/lib$l-webkit.so."* >/dev/null 2>&1; then
		echo "test-media: lib$l-webkit ($why)"
	else
		echo "test-media: FAIL: no lib$l-webkit ($why)"; failed=1
	fi
done <<EOF
avformat demuxing: WebM/Matroska, MP4, Ogg, WAV, MP3, FLAC
avcodec decoding, and parsing a camera's MJPEG
avutil frames, buffers, times
swresample audio into the output's rate and layout
swscale video frames into the formats WebKit draws and sends
EOF
[ "$failed" = 0 ] || exit 1

# Kind name -- what the engine uses it for. (The same list is in
# tests/media-decoders.c.) Checked in the configuration FFmpeg was built
# with, which recipes/ffmpeg.build keeps beside the libraries: they're
# stripped, and a cross build can't run them.
config=$prefix/share/ffmpeg-webkit/config_components.h
[ -f "$config" ] || die "no $config (recipes/ffmpeg.build)"
while read -r kind name why; do
	[ -n "$kind" ] || continue
	def=CONFIG_$(echo "${name}_$kind" | tr '[:lower:]' '[:upper:]')
	if grep -q "^#define $def 1\$" "$config"; then
		echo "test-media: $kind $name ($why)"
	else
		echo "test-media: FAIL: no $kind $name ($why)"; failed=1
	fi
done <<EOF
demuxer matroska WebM and Matroska
demuxer mov MP4
demuxer ogg Ogg
demuxer wav WAV
demuxer mp3 MP3
demuxer flac FLAC
decoder libdav1d AV1, through dav1d
decoder vp8 VP8
decoder vp9 VP9
decoder h264 H.264
decoder hevc HEVC
decoder theora Theora
decoder mjpeg a camera's MJPEG
decoder opus Opus
decoder vorbis Vorbis
decoder aac AAC
decoder mp3float MP3
decoder flac FLAC
decoder ac3 AC-3
decoder eac3 E-AC-3
decoder pcm_s16le WAV
EOF
[ "$failed" = 0 ] || exit 1

# Running the preset's programs: only a Linux preset on a machine of its own
# architecture (CI runs on amd64 Linux, so linux-amd64 there).
case $(uname -m) in x86_64|amd64) host=amd64 ;; aarch64|arm64) host=arm64 ;; *) host= ;; esac
if [ "${OS:-linux}" != linux ] || [ "$(uname -s)" != Linux ] || [ "$ARCH" != "$host" ]; then
	echo "test-media: can't run $preset's programs here; configuration checked only"
	echo "test-media: ok"
	exit 0
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/media-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
clang --target="$TRIPLE" --sysroot="$SYSROOT_DIR" -fuse-ld=lld -O2 -I"$prefix/include" \
	-o "$tmp/media-decoders" "$root/tests/media-decoders.c" \
	-L"$lib" -Wl,-rpath,"$lib" -lavformat-webkit -lavcodec-webkit -lavutil-webkit ||
	die "can't build tests/media-decoders.c against the runtime's FFmpeg"
"$tmp/media-decoders" || die "FFmpeg doesn't find what the engine plays with"
echo "test-media: ok"
