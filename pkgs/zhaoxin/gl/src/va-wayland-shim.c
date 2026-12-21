/*
 * Make mpv's Wayland VAAPI hwdec use the vendor DRM display.
 *
 * mpv 0.42's hwdec_vaapi.c only tries vaGetDisplayDRM() when the GPU context
 * provides drm_params_v2 (X11/DRM), not on Wayland.  It tries
 * vaGetDisplayWl() first; this preload redirects that call to
 * vaGetDisplayDRM("/dev/dri/renderD128").
 *
 * Build:
 *   gcc -shared -fPIC -O2 va-wayland-shim.c -o va-wayland-shim.so -ldl
 *
 * Run:
 *   LD_PRELOAD=$PWD/va-wayland-shim.so \
 *     mpv --hwdec=vaapi --vo=gpu --gpu-context=wayland file.mp4
 *
 * Optional: ZX_VA_DEVICE=/dev/dri/card1
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <fcntl.h>
#include <stdlib.h>
#include <unistd.h>
#include <va/va.h>

typedef VADisplay *(*va_get_display_drm_fn)(int fd);

VADisplay *vaGetDisplayWl(void *wl_display)
{
    (void)wl_display;

    static VADisplay *cached;
    static int fd = -1;
    if (cached)
        return cached;

    const char *dev = getenv("ZX_VA_DEVICE");
    if (!dev || !*dev)
        dev = "/dev/dri/renderD128";

    fd = open(dev, O_RDWR | O_CLOEXEC);
    if (fd < 0)
        return NULL;

    va_get_display_drm_fn get_drm =
        (va_get_display_drm_fn)dlsym(RTLD_NEXT, "vaGetDisplayDRM");
    if (!get_drm)
        return NULL;

    cached = get_drm(fd);
    return cached;
}
