/* Copyright (C) 2026 Joseph Maloney
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * Built by scripts/test-runtime.sh into a shared library linked against the
 * runtime's static libraries with --exclude-libs,ALL, the way the engine
 * links them: one call into each library, and none of their symbols may be
 * exported. */
#include <stddef.h>
#include <stdio.h>
#include <zstd.h>
#include <brotli/encode.h>
#include <jpeglib.h>
#include <sqlite3.h>
#include <webp/encode.h>
#include <event2/event.h>
#include <opus/opus.h>
#include <dav1d/dav1d.h>
#include <libxml/xmlversion.h>
#include <libxslt/xsltconfig.h>
#include <libxslt/xslt.h>
#include <unicode/uversion.h>
#include <openssl/crypto.h>
#include <hb.h>
#include <hb-icu.h>
#include <vpx/vpx_codec.h>
#include <vpx/vp8dx.h>
#include <glib.h>
#include <gio/gio.h>
#include <libsoup/soup.h>
#include <gst/gst.h>
#include <gst/app/gstappsink.h>
#include <gst/pbutils/pbutils.h>

__attribute__((visibility("default"))) size_t runtime_probe(void)
{
	struct jpeg_error_mgr jerr;
	size_t n = 0;

	n += ZSTD_versionNumber();
	n += (size_t)vpx_codec_version() + (vpx_codec_vp9_dx() != NULL);
	n += glib_major_version + (g_type_from_name("GObject") != 0) + (g_file_new_for_path("/") != NULL) + soup_get_major_version();
	{
		guint major, minor, micro, nano;
		gst_version(&major, &minor, &micro, &nano);
		n += major + (gst_app_sink_get_type() != 0);
		gst_pb_utils_init();
	}
	n += BrotliEncoderVersion();
	n += jpeg_std_error(&jerr) != NULL;
	n += (size_t)sqlite3_libversion_number();
	n += (size_t)WebPGetEncoderVersion();
	n += event_get_version_number();
	n += opus_get_version_string() != NULL;
	n += dav1d_version() != NULL;
	xmlCheckVersion(LIBXML_VERSION);
	n += (size_t)xsltLibxsltVersion;
	{
		UVersionInfo v;
		u_getVersion(v);
		n += v[0];
	}
	n += (size_t)OpenSSL_version_num();
	n += hb_icu_get_unicode_funcs() != NULL;
	n += hb_version_atleast(1, 0, 0);
	return n;
}
