/*
 * Make the Zhaoxin C-960 GLSL compiler accept GSK's shaders.
 *
 * The vendor compiler (GL 3.2 / GLSL 1.50) rejects arrays used as function
 * return or parameter types.  GSK builds its geometry/shape helpers on
 *     #define Rect vec4[1]
 *     #define RoundedRect vec4[3]
 * so every shader fails with "GLSL:NNN: error: before '(' token" and GTK4
 * windows end up as colour blocks.
 *
 * Hook g_resources_lookup_data() and rewrite the two definitions plus the
 * four accessor bodies while GTK loads
 * /org/gtk/libgsk/shaders/gl/*.glsl.  Intercepting GL entry points does not
 * work: libepoxy resolves them without going through the PLT.
 *
 * This is a workaround; the real fix is to change Rect/RoundedRect into
 * structs in gtk's gsk/gpu/shaders/rect.glsl and roundedrect.glsl.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct _GBytes GBytes;
typedef unsigned long gsize;

typedef GBytes *(*lookup_fn)(const char *, int, void **);
typedef GBytes *(*bytes_new_take_fn)(void *, size_t);
typedef const void *(*bytes_get_data_fn)(GBytes *, size_t *);
typedef void (*bytes_unref_fn)(GBytes *);

static lookup_fn real_lookup;
static int dumped;

static char *repl_all(char *s, const char *from, const char *to)
{
  size_t fl = strlen(from), tl = strlen(to);
  char *p = s;

  while ((p = strstr(p, from)) != NULL) {
    size_t sl = strlen(s);
    size_t tail = sl - (size_t)(p - s) - fl;
    size_t off = (size_t)(p - s);
    char *n = malloc(sl - fl + tl + 1);

    memcpy(n, s, off);
    memcpy(n + off, to, tl);
    memcpy(n + off + tl, p + fl, tail + 1);
    free(s);
    s = n;
    p = s + off + tl;
  }
  return s;
}

static char *repl_after(char *s, const char *anchor, const char *from,
                        const char *to)
{
  char *a = strstr(s, anchor);
  char *p;

  if (!a)
    return s;
  p = strstr(a + strlen(anchor), from);
  if (!p)
    return s;
  {
    size_t sl = strlen(s), fl = strlen(from), tl = strlen(to);
    size_t off = (size_t)(p - s);
    size_t tail = sl - off - fl;
    char *n = malloc(sl - fl + tl + 1);

    memcpy(n, s, off);
    memcpy(n + off, to, tl);
    memcpy(n + off + tl, p + fl, tail + 1);
    free(s);
    return n;
  }
}

static char *rewrite(const char *data, size_t len)
{
  char *s = malloc(len + 1);

  memcpy(s, data, len);
  s[len] = 0;
  s = repl_all(s, "#define Rect vec4[1]",
               "struct Rect { vec4 v; };");
  s = repl_all(s, "#define RoundedRect vec4[3]",
               "struct RoundedRect { vec4 b; vec4 w; vec4 h; };");
  s = repl_after(s, "rect_bounds (Rect r)", "r[0]", "r.v");
  s = repl_after(s, "rounded_rect_bounds (RoundedRect r)", "r[0]", "r.b");
  s = repl_after(s, "rounded_rect_corner_widths (RoundedRect r)", "r[1]",
                 "r.w");
  s = repl_after(s, "rounded_rect_corner_heights (RoundedRect r)", "r[2]",
                 "r.h");
  return s;
}

GBytes *g_resources_lookup_data(const char *path, int flags, void **error)
{
  bytes_new_take_fn bytes_new_take;
  bytes_get_data_fn bytes_get_data;
  bytes_unref_fn bytes_unref;
  const char *data;
  GBytes *b;
  char *fixed;
  gsize len;

  if (!real_lookup)
    real_lookup = (lookup_fn)dlsym(RTLD_NEXT, "g_resources_lookup_data");
  if (!real_lookup)
    return NULL;

  b = real_lookup(path, flags, error);
  if (!b || !strstr(path, "/libgsk/shaders/gl/"))
    return b;

  /* Resolve lazily so the preload does not carry unresolved symbols. */
  bytes_new_take = (bytes_new_take_fn)dlsym(RTLD_DEFAULT, "g_bytes_new_take");
  bytes_get_data = (bytes_get_data_fn)dlsym(RTLD_DEFAULT, "g_bytes_get_data");
  bytes_unref = (bytes_unref_fn)dlsym(RTLD_DEFAULT, "g_bytes_unref");
  if (!bytes_new_take || !bytes_get_data || !bytes_unref)
    return b;

  data = bytes_get_data(b, &len);
  fixed = rewrite(data, len);
  if (getenv("ZX_SHADER_FIX_DUMP") && !dumped) {
    FILE *f = fopen(getenv("ZX_SHADER_FIX_DUMP"), "w");
    if (f) {
      fputs(fixed, f);
      fclose(f);
    }
    dumped = 1;
  }
  {
    GBytes *nb = bytes_new_take(fixed, strlen(fixed));
    bytes_unref(b);
    return nb;
  }
}
