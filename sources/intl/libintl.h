/*
 * Copyright (C) 2026 Joseph Maloney
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * libintl.h: the runtime's own gettext interface, for systems whose C
 * library has none (FreeBSD and NextBSD). GNU gettext's names, so code
 * written for it builds unchanged; the calls return the untranslated text
 * (the runtime is built without translations). The library is linked into
 * each runtime library with hidden symbols, so it never takes the place of
 * a system libintl another library in the process uses.
 */

#ifndef WEBKIT_RUNTIME_LIBINTL_H
#define WEBKIT_RUNTIME_LIBINTL_H

#include <locale.h>

/* A translation of a format string is a format string with the same
   arguments, as in GNU gettext's header. */
#if defined(__GNUC__) || defined(__clang__)
#define LIBINTL_FORMAT_ARG(n) __attribute__((__format_arg__(n)))
#else
#define LIBINTL_FORMAT_ARG(n)
#endif

#ifdef __cplusplus
extern "C" {
#endif

char *libintl_gettext(const char *msgid) LIBINTL_FORMAT_ARG(1);
char *libintl_dgettext(const char *domain, const char *msgid) LIBINTL_FORMAT_ARG(2);
char *libintl_dcgettext(const char *domain, const char *msgid, int category)
    LIBINTL_FORMAT_ARG(2);
char *libintl_ngettext(const char *msgid, const char *msgid_plural, unsigned long n)
    LIBINTL_FORMAT_ARG(1) LIBINTL_FORMAT_ARG(2);
char *libintl_dngettext(const char *domain, const char *msgid,
    const char *msgid_plural, unsigned long n) LIBINTL_FORMAT_ARG(2) LIBINTL_FORMAT_ARG(3);
char *libintl_dcngettext(const char *domain, const char *msgid,
    const char *msgid_plural, unsigned long n, int category)
    LIBINTL_FORMAT_ARG(2) LIBINTL_FORMAT_ARG(3);
char *libintl_textdomain(const char *domainname);
char *libintl_bindtextdomain(const char *domainname, const char *dirname);
char *libintl_bind_textdomain_codeset(const char *domainname, const char *codeset);

#define gettext libintl_gettext
#define dgettext libintl_dgettext
#define dcgettext libintl_dcgettext
#define ngettext libintl_ngettext
#define dngettext libintl_dngettext
#define dcngettext libintl_dcngettext
#define textdomain libintl_textdomain
#define bindtextdomain libintl_bindtextdomain
#define bind_textdomain_codeset libintl_bind_textdomain_codeset

#ifdef __cplusplus
}
#endif

#endif /* WEBKIT_RUNTIME_LIBINTL_H */
