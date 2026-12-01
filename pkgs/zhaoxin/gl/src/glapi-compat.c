/*
 * libglapi.so.0 compatibility shim for the Zhaoxin vendor driver.
 *
 * The vendor zx_vndri.so does not link libglapi; at context creation it
 * dlopens "libglapi.so.0" (or "libglapi_<name>.so.0") and dlsyms the
 * classic Mesa glapi entry points.  The vendor package ships the same
 * glapi renamed to *_zx in libglapi_zx.so.0, so the plain names are
 * missing and dlsym() returns NULL -> the driver jumps to address 0.
 *
 * This shim exports the plain names and forwards them to the *_zx
 * symbols.  The dispatch table therefore lands in libglapi_zx.so.0, the
 * same library whose gl* stubs libEGL_zx hands to glvnd.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stddef.h>

static void *handle;

static void *zx_sym(const char *name)
{
  if (!handle)
    handle = dlopen("libglapi_zx.so.0", RTLD_NOW | RTLD_GLOBAL);
  if (!handle)
    return NULL;
  return dlsym(handle, name);
}

unsigned int _glapi_get_dispatch_table_size(void)
{
  static unsigned int (*fn)(void);
  if (!fn)
    fn = (unsigned int (*)(void))zx_sym("_glapi_get_dispatch_table_sizezx");
  return fn ? fn() : 0;
}

int _glapi_add_dispatch(const char *const *names, const char *suffix)
{
  static int (*fn)(const char *const *, const char *);
  if (!fn)
    fn = (int (*)(const char *const *, const char *))zx_sym("_glapi_add_dispatchzx");
  return fn ? fn(names, suffix) : -1;
}

void *_glapi_get_context(void)
{
  static void *(*fn)(void);
  if (!fn)
    fn = (void *(*)(void))zx_sym("_glapi_get_contextzx");
  return fn ? fn() : NULL;
}

void _glapi_set_context(void *context)
{
  static void (*fn)(void *);
  if (!fn)
    fn = (void (*)(void *))zx_sym("_glapi_set_contextzx");
  if (fn)
    fn(context);
}

void _glapi_set_dispatch(void *dispatch)
{
  static void (*fn)(void *);
  if (!fn)
    fn = (void (*)(void *))zx_sym("_glapi_set_dispatchzx");
  if (fn)
    fn(dispatch);
}

void *_glapi_get_dispatch(void)
{
  static void *(*fn)(void);
  if (!fn)
    fn = (void *(*)(void))zx_sym("_glapi_get_dispatchzx");
  return fn ? fn() : NULL;
}
