#include <stdlib.h>

#include "my_application.h"

int main(int argc, char** argv) {
  // On a Wayland session, EGL must use the Wayland platform. Started from
  // systemd or the KDE menu, EGL_PLATFORM is unset; the NVIDIA EGL driver
  // then picks another platform and Flutter draws nothing: the overlay pill
  // and the `plauder ui` window stayed invisible (2026-12-03). Started from
  // a terminal it worked, because the shell had EGL_PLATFORM=wayland.
  const char* wayland = getenv("WAYLAND_DISPLAY");
  if (wayland != nullptr && wayland[0] != '\0') {
    setenv("EGL_PLATFORM", "wayland", 0);
  }
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
