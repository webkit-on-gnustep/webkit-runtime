/* Copyright (C) 2026 Joseph Maloney
 * SPDX-License-Identifier: BSD-2-Clause
 *
 * Built against a sysroot by scripts/test-sysroot.sh: uses pthreads, dlopen
 * and the libraries the engine takes from the OS, so the link shows they
 * resolve and the binary shows which glibc versions it needs. */
#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>
#include <EGL/egl.h>
#include <fontconfig/fontconfig.h>
#include <xkbcommon/xkbcommon.h>

static void *worker(void *arg) { return arg; }

int main(void)
{
	pthread_t t;
	void *h = dlopen("libz.so.1", RTLD_LAZY);
	pthread_create(&t, NULL, worker, NULL);
	pthread_join(t, NULL);
	printf("hello %p %p %p %p\n", h, (void *)eglGetDisplay, (void *)FcInit, (void *)xkb_context_new);
	return 0;
}
