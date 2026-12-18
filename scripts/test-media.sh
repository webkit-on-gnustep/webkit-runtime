#!/bin/sh
# Copyright (C) 2026 Joseph Maloney
# SPDX-License-Identifier: BSD-2-Clause
#
# test-media.sh <preset>: check the runtime has the GStreamer plugins WebKit's
# media and capture pipelines build on, and, where this machine can run the
# preset's programs, that a camera's MJPEG decodes the way WebKit decodes it.
#
# A camera sends MJPEG unparsed (V4L2's cameras and NextBSD's camerad alike).
# FFmpeg's avdec_mjpeg takes only parsed JPEG, so without jpegparse or
# jpegdec, decodebin3 finds "no suitable plugins", and getUserMedia opens the
# camera (its light comes on) but no frame reaches the page
# (webkit-on-gnustep/webkit-engine#32).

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
plugins=$prefix/lib/gstreamer-1.0

# Plugin -- what WebKit uses it for.
failed=0
while read -r p why; do
	[ -n "$p" ] || continue
	if [ -f "$plugins/libgst$p.so" ]; then
		echo "test-media: $p ($why)"
	else
		echo "test-media: FAIL: no $p plugin ($why)"; failed=1
	fi
done <<EOF
coreelements queue, valve, capsfilter, fakesink: every pipeline
app appsink: frames from a capture pipeline into WebKit
playback decodebin3, uridecodebin3: media and capture
typefindfunctions finding what a stream is
videoconvertscale capture: the camera's format and size into WebKit's
videorate capture: the frame rate a page asks for
libav FFmpeg's decoders: H.264, VP8/VP9, AAC, MJPEG (parsed)
jpeg jpegdec: a camera's MJPEG
jpegformat jpegparse: frames a camera's MJPEG for avdec_mjpeg
EOF
[ "$failed" = 0 ] || exit 1

# Running the preset's programs: only a Linux preset on a machine of its own
# architecture (CI runs on amd64 Linux, so linux-amd64 there).
case $(uname -m) in x86_64|amd64) host=amd64 ;; aarch64|arm64) host=arm64 ;; *) host= ;; esac
if [ "${OS:-linux}" != linux ] || [ "$(uname -s)" != Linux ] || [ "$ARCH" != "$host" ]; then
	echo "test-media: can't run $preset's programs here; plugins checked only"
	echo "test-media: ok"
	exit 0
fi

launch=$prefix/bin/gst-launch-1.0
[ -x "$launch" ] || die "no $launch (gstreamer's tools)"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/media-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
LD_LIBRARY_PATH=$prefix/lib GST_PLUGIN_SYSTEM_PATH=$plugins GST_PLUGIN_PATH= \
GST_PLUGIN_SCANNER=$prefix/libexec/gstreamer-1.0/gst-plugin-scanner \
GST_REGISTRY=$tmp/registry.bin
export LD_LIBRARY_PATH GST_PLUGIN_SYSTEM_PATH GST_PLUGIN_PATH GST_PLUGIN_SCANNER GST_REGISTRY

# Ten JPEG frames in a file, from FFmpeg's encoder: read back with filesrc,
# they come unparsed, as a camera's do, and stamped with the clock as they're
# read (do-timestamp), as a camera's are; videorate refuses frames without
# times. (A demuxer won't do: its JPEG comes out parsed.)
"$launch" -q videotestsrc num-buffers=10 ! video/x-raw,width=320,height=240,framerate=30/1 \
	! avenc_mjpeg ! filesink location="$tmp/camera.mjpeg" >"$tmp/encode.log" 2>&1 ||
	{ cat "$tmp/encode.log"; die "couldn't make the MJPEG test stream"; }

# WebKit's camera chain (GStreamerVideoCapturer::createConverter): a capsfilter
# for the camera's type, decodebin3, videoconvertscale and videorate, then the
# caps the page asked for.
if "$launch" -v filesrc location="$tmp/camera.mjpeg" do-timestamp=true \
	! capsfilter caps="image/jpeg,width=320,height=240,framerate=30/1" \
	! decodebin3 ! videoconvertscale ! videorate skip-to-first=true \
	! video/x-raw,format=I420,width=320,height=240 \
	! fakesink name=frames silent=false >"$tmp/decode.log" 2>&1; then
	n=$(grep -c 'last-message = chain' "$tmp/decode.log" || true)
	[ "$n" -gt 0 ] || { tail -20 "$tmp/decode.log"; die "a camera's MJPEG decoded to no frames"; }
	echo "test-media: a camera's MJPEG decodes the way WebKit decodes it ($n frames)"
else
	tail -20 "$tmp/decode.log"
	die "a camera's MJPEG doesn't decode the way WebKit decodes it"
fi
echo "test-media: ok"
