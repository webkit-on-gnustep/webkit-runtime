/* Copyright (C) 2026 Joseph Maloney
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * Built by scripts/test-runtime.sh into a shared library linked against the
 * runtime's static libraries with --exclude-libs,ALL, the way the engine
 * links them: their functions must work and none may be exported. */
#include <stddef.h>
#include <stdio.h>
#include <zstd.h>
#include <brotli/encode.h>
#include <jpeglib.h>

__attribute__((visibility("default"))) unsigned runtime_probe(void)
{
	struct jpeg_error_mgr jerr;
	return ZSTD_versionNumber() + BrotliEncoderVersion() + (jpeg_std_error(&jerr) != NULL);
}
