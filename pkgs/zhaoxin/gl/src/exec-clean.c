/*
 * Keep the vendor GL environment inside gnome-shell.
 *
 * The shell needs LD_LIBRARY_PATH / LD_PRELOAD / __EGL_VENDOR_LIBRARY_FILENAMES
 * to load the vendor stack, but every app it spawns would inherit them:
 * apps would pick Mesa 21 libgbm + the vendor EGL, and Mesa-based tools
 * (Xwayland, gsd-xsettings) would try to load the "zx" DRI driver.
 *
 * Interpose execve()/execv()/execvp() and strip those variables from the
 * child environment.  gnome-shell launches apps through GLib's g_spawn,
 * which ends in execve(), so this covers the app grid, dash and
 * gnome-control-center.  D-Bus/systemd activated services never had the
 * shell environment in the first place.
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static const char *const strip[] = {
  "LD_PRELOAD",
  "LD_LIBRARY_PATH",
  "__EGL_VENDOR_LIBRARY_FILENAMES",
  "LIBGL_DRIVERS_PATH",
  "MESA_LOADER_DRIVER_OVERRIDE",
};

static int should_strip(const char *entry)
{
  for (unsigned i = 0; i < sizeof(strip) / sizeof(strip[0]); i++) {
    size_t n = strlen(strip[i]);
    if (strncmp(entry, strip[i], n) == 0 && entry[n] == '=')
      return 1;
  }
  return 0;
}

/* Returns a filtered copy, or envp itself when nothing has to change. */
static char **clean_envp(char *const envp[])
{
  unsigned count = 0, kept = 0, droppped = 0;
  char **out;

  if (!envp)
    return NULL;

  for (count = 0; envp[count]; count++) {
    if (should_strip(envp[count]))
      droppped++;
  }
  if (!droppped)
    return (char **)envp;

  out = calloc(count - droppped + 1, sizeof(char *));
  if (!out)
    return (char **)envp;

  for (unsigned i = 0; i < count; i++) {
    if (!should_strip(envp[i]))
      out[kept++] = envp[i];
  }
  return out;
}

/* The Nixpkgs gnome-shell binary is a C wrapper that execs
 * .gnome-shell-wrapped; that exec must keep the vendor environment. */
static int is_shell_exec(const char *path)
{
  return path && strstr(path, "gnome-shell") != NULL;
}

int execve(const char *path, char *const argv[], char *const envp[])
{
  static int (*real)(const char *, char *const[], char *const[]);
  if (!real)
    real = (int (*)(const char *, char *const[], char *const[]))dlsym(
        RTLD_NEXT, "execve");
  return real ? real(path, argv,
                     is_shell_exec(path) ? (char **)envp : clean_envp(envp))
              : -1;
}

int execv(const char *path, char *const argv[])
{
  extern char **environ;
  return execve(path, argv, environ);
}

int execvp(const char *file, char *const argv[])
{
  extern char **environ;
  static int (*real)(const char *, char *const[], char *const[]);
  if (!real)
    real = (int (*)(const char *, char *const[], char *const[]))dlsym(
        RTLD_NEXT, "execvpe");
  return real ? real(file, argv, clean_envp(environ)) : -1;
}
