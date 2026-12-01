/*
 * Force libEGL_zx onto its pre-modifiers2 compatibility path.
 *
 * libEGL_zx probes dlsym(RTLD_DEFAULT, "gbm_bo_create_with_modifiers2").
 * If the symbol exists it takes a "strict" GBM path that reads
 * gbm_dri_device.driver_name at an offset from an older Mesa layout and
 * then insists the GBM backend is named "zx".  Modern libgbm cannot
 * satisfy both, and the strict path loads a garbage driver name.
 *
 * Mutter 51 needs the symbol at link time, so we keep it in libgbm and
 * hide it from this one dlsym() probe instead.  No vendor binary is
 * modified; the effect is exactly the fallback path that already works.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <string.h>

typedef void *(*dlsym_fn)(void *, const char *);

static dlsym_fn real_dlsym;

static dlsym_fn get_real(void)
{
  if (!real_dlsym) {
    real_dlsym = (dlsym_fn)dlvsym(RTLD_NEXT, "dlsym", "GLIBC_2.34");
    if (!real_dlsym)
      real_dlsym = (dlsym_fn)dlvsym(RTLD_NEXT, "dlsym", "GLIBC_2.2.5");
  }
  return real_dlsym;
}

void *dlsym(void *handle, const char *name)
{
  dlsym_fn fn = get_real();

  if (handle == RTLD_DEFAULT && name &&
      strcmp(name, "gbm_bo_create_with_modifiers2") == 0)
    return NULL;

  return fn ? fn(handle, name) : NULL;
}
