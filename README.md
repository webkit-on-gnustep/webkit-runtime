# webkit-runtime

WebKit's dependency libraries, built once per platform for the portable WebKit
engine SDK ([webkit-engine](https://github.com/webkit-on-gnustep/webkit-engine)).
With them, one engine SDK per architecture runs on any glibc Linux with glibc
2.31 or newer (systemd-free or not), and one on FreeBSD 15.1 or newer and
NextBSD, instead of one SDK per distribution.

**Work in progress** (phase 2 of the "Portable WebKit Engine" design). The plan:

- **Linux** (`linux-amd64`, `linux-arm64`): built with a modern clang on a
  Devuan 6 host against a **Devuan 4 (chimaera) sysroot** (glibc 2.31, no
  systemd), so the result runs on every newer glibc. LLVM's libc++ is linked
  statically and hidden.
- **FreeBSD/NextBSD** (`freebsd15-amd64`, `freebsd15-arm64`): cross-built on
  Linux with the same clang against a **FreeBSD 15.1 sysroot** (the oldest
  supported 15.x release); the OS libraries that come from packages (Mesa,
  Fontconfig, ...) are under `/usr/local`. Sound is OSS, not ALSA, and GLib
  links in its own small libintl (FreeBSD's libc has no gettext).
- **What it holds**, split three ways in the engine:
  - static and hidden inside libWPEWebKit: ICU, HarfBuzz, libxml2, libxslt,
    SQLite, OpenSSL, libwebp, libjpeg-turbo, brotli, zstd, libevent, Opus,
    libvpx;
  - private shared libraries next to the engine: GLib, GIO, glib-networking,
    libsoup, GStreamer and its plugins, FFmpeg;
  - not here, from the OS: libc, Mesa/EGL/GLES, libdrm, X11, xkbcommon,
    Fontconfig, FreeType, expat, zlib, libpng, and ALSA on Linux.
- **Built with** GStreamer's cerbero for the GStreamer half, plus plain
  recipes for the rest.

Like webkit-engine, it builds with `utils/build-script --preset <name>
[--archive]` (POSIX sh, Apple's build roots) and needs no GNUstep.

A recipe can carry patches in `patches/<name>/`, named by `PATCHES` or, for
FreeBSD builds only, `FREEBSD_PATCHES`; each says where it came from in an
`Origin:` line. The FreeBSD runtime's GStreamer OSS plugin carries NextBSD's
(`patches/gst-plugins-good/`): devices named as NextBSD's audiod names them,
the output changed while playing, and live sound kept in step with audiod's
mixer. It reads audiod's `/var/run/audiod.plist` and does nothing different
where there is none.

## License

BSD-2-Clause for the files written for this repository (see `LICENSE`). The
libraries it builds keep their own licenses.
