/* Copyright (C) 2026 Joseph Maloney
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * Built and run by scripts/test-media.sh where this machine runs the
 * preset's programs: looks up, through FFmpeg's API as the engine does, the
 * demuxers and decoders the engine's media plays with (the same list as in
 * test-media.sh). Exits non-zero if one is missing. */
#include <stdio.h>
#include <libavcodec/avcodec.h>
#include <libavformat/avformat.h>

int main(void)
{
	static const char *const demuxers[] = { "matroska", "mov", "ogg", "wav", "mp3", "flac" };
	static const char *const decoders[] = { "libdav1d", "vp8", "vp9", "h264", "hevc", "theora", "mjpeg",
		"opus", "vorbis", "aac", "mp3float", "flac", "ac3", "eac3", "pcm_s16le" };
	int failed = 0;
	size_t i;

	for (i = 0; i < sizeof demuxers / sizeof *demuxers; i++) {
		int found = av_find_input_format(demuxers[i]) != NULL;
		printf("media-decoders: %sdemuxer %s\n", found ? "" : "FAIL: no ", demuxers[i]);
		failed |= !found;
	}
	for (i = 0; i < sizeof decoders / sizeof *decoders; i++) {
		int found = avcodec_find_decoder_by_name(decoders[i]) != NULL;
		printf("media-decoders: %sdecoder %s\n", found ? "" : "FAIL: no ", decoders[i]);
		failed |= !found;
	}
	return failed;
}
