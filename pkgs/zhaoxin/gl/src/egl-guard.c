/*
 * Stop Mutter/Cogl from asking the vendor EGL for EGL_BUFFER_AGE_EXT.
 *
 * In a real GNOME session Mutter queries the buffer age on the scanout
 * surface.  libEGL_zx then tries to create a buffer through a
 * gbm_device-shaped pointer that only its own libgbm understands; with
 * the Mesa 21 libgbm we ship it jumps to a garbage function pointer and
 * crashes gnome-shell.
 *
 * Returning 0 ("no valid age") makes Cogl damage the whole frame.  It
 * costs some bandwidth but avoids the broken vendor path entirely.
 * Both the direct symbol and eglGetProcAddress lookups are covered.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <string.h>

typedef void *EGLDisplay;
typedef void *EGLSurface;
typedef unsigned int EGLBoolean;
typedef int EGLint;

#define EGL_BUFFER_AGE_EXT 0x313D

static EGLBoolean (*real_query_surface)(EGLDisplay, EGLSurface, EGLint,
                                        EGLint *);

EGLBoolean eglQuerySurface(EGLDisplay dpy, EGLSurface surface, EGLint attribute,
                           EGLint *value)
{
  if (attribute == EGL_BUFFER_AGE_EXT) {
    if (value)
      *value = 0;
    return 1;
  }

  if (!real_query_surface)
    real_query_surface =
        (EGLBoolean (*)(EGLDisplay, EGLSurface, EGLint, EGLint *))dlsym(
            RTLD_NEXT, "eglQuerySurface");
  if (!real_query_surface)
    return 0;
  return real_query_surface(dpy, surface, attribute, value);
}

void *eglGetProcAddress(const char *name)
{
  static void *(*real_get_proc)(const char *);

  if (name && strcmp(name, "eglQuerySurface") == 0)
    return (void *)eglQuerySurface;

  if (!real_get_proc)
    real_get_proc = (void *(*)(const char *))dlsym(RTLD_NEXT,
                                                   "eglGetProcAddress");
  return real_get_proc ? real_get_proc(name) : NULL;
}
