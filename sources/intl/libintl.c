/*
 * Copyright (C) 2026 Joseph Maloney
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * The runtime's own libintl (see libintl.h): no catalogs, so every message
 * comes back as it was given. It remembers the text domain and the folders
 * and codesets bound to domains, as callers may ask for them back.
 *
 * Built with hidden symbols and linked into each library that uses it, so
 * nothing exports these names.
 */

#include "libintl.h"

#include <pthread.h>
#include <stdlib.h>
#include <string.h>

#define MAX_DOMAINS 32

struct binding {
	char *domain;
	char *dirname;
	char *codeset;
};

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static char *current_domain;
static struct binding bindings[MAX_DOMAINS];
static const char default_domain[] = "messages";
static const char default_dirname[] = "/usr/share/locale";

char *
libintl_gettext(const char *msgid)
{
	return (char *)msgid;
}

char *
libintl_dgettext(const char *domain, const char *msgid)
{
	(void)domain;
	return (char *)msgid;
}

char *
libintl_dcgettext(const char *domain, const char *msgid, int category)
{
	(void)domain; (void)category;
	return (char *)msgid;
}

char *
libintl_ngettext(const char *msgid, const char *msgid_plural, unsigned long n)
{
	return (char *)(n == 1 ? msgid : msgid_plural);
}

char *
libintl_dngettext(const char *domain, const char *msgid,
    const char *msgid_plural, unsigned long n)
{
	(void)domain;
	return (char *)(n == 1 ? msgid : msgid_plural);
}

char *
libintl_dcngettext(const char *domain, const char *msgid,
    const char *msgid_plural, unsigned long n, int category)
{
	(void)domain; (void)category;
	return (char *)(n == 1 ? msgid : msgid_plural);
}

char *
libintl_textdomain(const char *domainname)
{
	char *result, *copy;

	pthread_mutex_lock(&lock);
	if (domainname != NULL && (copy = strdup(domainname)) != NULL) {
		/* The old name is kept: a caller may still hold it. */
		current_domain = copy;
	}
	result = current_domain != NULL ? current_domain : (char *)default_domain;
	pthread_mutex_unlock(&lock);
	return result;
}

/* The binding for domainname, made if create; NULL if there's none (or no
   room). Called with the lock held. */
static struct binding *
binding_for(const char *domainname, int create)
{
	int i;

	for (i = 0; i < MAX_DOMAINS && bindings[i].domain != NULL; i++)
		if (strcmp(bindings[i].domain, domainname) == 0)
			return &bindings[i];
	if (!create || i == MAX_DOMAINS || (bindings[i].domain = strdup(domainname)) == NULL)
		return NULL;
	return &bindings[i];
}

char *
libintl_bindtextdomain(const char *domainname, const char *dirname)
{
	struct binding *b;
	char *result = NULL, *copy;

	if (domainname == NULL || domainname[0] == '\0')
		return NULL;
	pthread_mutex_lock(&lock);
	if ((b = binding_for(domainname, dirname != NULL)) != NULL) {
		if (dirname != NULL && (copy = strdup(dirname)) != NULL)
			b->dirname = copy;
		result = b->dirname;
	}
	if (result == NULL)
		result = (char *)(dirname != NULL ? dirname : default_dirname);
	pthread_mutex_unlock(&lock);
	return result;
}

char *
libintl_bind_textdomain_codeset(const char *domainname, const char *codeset)
{
	struct binding *b;
	char *result = NULL, *copy;

	if (domainname == NULL || domainname[0] == '\0')
		return NULL;
	pthread_mutex_lock(&lock);
	if ((b = binding_for(domainname, codeset != NULL)) != NULL) {
		if (codeset != NULL && (copy = strdup(codeset)) != NULL)
			b->codeset = copy;
		result = b->codeset;
	}
	pthread_mutex_unlock(&lock);
	return result;
}
