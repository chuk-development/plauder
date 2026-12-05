#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include <stdlib.h>
#include <string.h>

#ifdef HAVE_LAYER_SHELL
#include <gtk-layer-shell.h>
#endif

#include "flutter/generated_plugin_registrant.h"

// Overlay pill: the window is exactly this big, nothing around it. Keep in
// sync with kOverlayWidth/kOverlayHeight in lib/ui/overlay.dart.
static const int kOverlayWidth = 208;
static const int kOverlayHeight = 44;
static const int kOverlayBottomMargin = 56;

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  gboolean overlay;
  // The overlay is a wlr-layer-shell surface (wlroots compositors such as
  // dwl, sway, Hyprland; GNOME has no layer shell). Else a plain window that
  // Dart moves through KWin (kdotool) or that X11 places itself.
  gboolean layer;
  // Layer mode: map the surface only while the pill has something to show.
  // Each map creates a new layer surface, and the compositor puts it on the
  // monitor that has the focus.
  gboolean remap;
  FlMethodChannel* window_channel;
  FlView* view;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Empty input region: clicks always go through the pill.
static void clear_input_region(GtkWidget* window) {
  cairo_region_t* none = cairo_region_create();
  gtk_widget_input_shape_combine_region(window, none);
  cairo_region_destroy(none);
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  GtkWidget* window = gtk_widget_get_toplevel(GTK_WIDGET(view));
  // Layer mode with remap: the pill maps on the first "show" from Dart.
  if (self->overlay && self->layer && self->remap) return;
  gtk_widget_show(window);
  // A plain overlay window stays mapped for the whole session and only
  // draws nothing when idle. Under KWin, hide + show lost every frame after
  // the first one (2026-12-03).
  if (self->overlay) clear_input_region(window);
}

// No layer shell (X11, or a compositor without it): place the pill at the
// bottom centre of the monitor under the pointer.
static void place_overlay(MyApplication* self) {
  GdkDisplay* display = gdk_display_get_default();
  GdkSeat* seat = gdk_display_get_default_seat(display);
  int px = 0, py = 0;
  gdk_device_get_position(gdk_seat_get_pointer(seat), nullptr, &px, &py);
  GdkMonitor* mon = gdk_display_get_monitor_at_point(display, px, py);
  GdkRectangle area;
  gdk_monitor_get_workarea(mon, &area);
  gtk_window_move(self->window, area.x + (area.width - kOverlayWidth) / 2,
                  area.y + area.height - kOverlayHeight - kOverlayBottomMargin);
}

// "show" for a plain window: returns the target top-left corner (bottom
// centre of the monitor under x/y). Dart moves the window there through
// KWin, since a Wayland client cannot place itself.
static void show_plain(MyApplication* self, FlMethodCall* call) {
  FlValue* args = fl_method_call_get_args(call);
  GdkDisplay* display = gdk_display_get_default();
  GdkMonitor* mon = nullptr;
  if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
    FlValue* x = fl_value_lookup_string(args, "x");
    FlValue* y = fl_value_lookup_string(args, "y");
    if (x != nullptr && y != nullptr) {
      mon = gdk_display_get_monitor_at_point(display, fl_value_get_int(x),
                                             fl_value_get_int(y));
    }
  }
  if (mon == nullptr) {
    place_overlay(self);
    fl_method_call_respond_success(call, nullptr, nullptr);
    return;
  }
  GdkRectangle area;
  gdk_monitor_get_workarea(mon, &area);
  int tx = area.x + (area.width - kOverlayWidth) / 2;
  int ty = area.y + area.height - kOverlayHeight - kOverlayBottomMargin;
  gtk_window_move(self->window, tx, ty);  // X11; ignored on Wayland
  g_autoptr(FlValue) res = fl_value_new_map();
  fl_value_set_string_take(res, "x", fl_value_new_int(tx));
  fl_value_set_string_take(res, "y", fl_value_new_int(ty));
  fl_method_call_respond_success(call, res, nullptr);
}

static void queue_resize_all(GtkWidget* widget, gpointer) {
  gtk_widget_queue_resize(widget);
  if (GTK_IS_CONTAINER(widget)) {
    gtk_container_forall(GTK_CONTAINER(widget), queue_resize_all, nullptr);
  }
}

// GTK makes a new wl_surface each time the window is shown again, but it
// maps the child widgets before that surface exists. Flutter's renderer
// widget moves its subsurface to the new surface only on map or on a size
// allocation, so after a remap it found no surface and the pill stayed
// empty (also the old "pill only visible once" under KWin). A resize of
// every widget makes it look again, now that the surface is there.
static void map_layer_surface(GtkWidget* window) {
  gtk_widget_show(window);
  clear_input_region(window);
  queue_resize_all(window, nullptr);
}

static void window_method_cb(FlMethodChannel* channel, FlMethodCall* call,
                             gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(call);
  GtkWidget* window = GTK_WIDGET(self->window);
  if (strcmp(method, "mode") == 0) {
    g_autoptr(FlValue) res =
        fl_value_new_string(self->layer ? "layer" : "window");
    fl_method_call_respond_success(call, res, nullptr);
    return;
  }
  if (strcmp(method, "show") == 0) {
    if (!self->layer) {
      show_plain(self, call);
      return;
    }
    // Layer surface. Also maps it again after the compositor closed it
    // (its monitor went away).
    if (!gtk_widget_get_mapped(window)) map_layer_surface(window);
  } else if (strcmp(method, "hide") == 0) {
    // Plain window: nothing, Dart draws an empty, transparent frame.
    if (self->layer && self->remap && gtk_widget_get_mapped(window)) {
      gtk_widget_hide(window);
    }
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  fl_method_call_respond_success(call, nullptr, nullptr);
}

static gboolean has_arg(char** args, const char* want) {
  for (char** a = args; a != nullptr && *a != nullptr; a++) {
    if (strcmp(*a, want) == 0) return TRUE;
  }
  return FALSE;
}

// Layer shell by default where it exists, except under KWin: there the pill
// is a plain window with KWin rules (a KWin layer surface cannot change
// monitors without a remap, and Flutter drew nothing after that).
// PLAUDER_LAYER_SHELL=1 or =0 overrides.
static gboolean want_layer_shell() {
#ifdef HAVE_LAYER_SHELL
  const char* wl = getenv("WAYLAND_DISPLAY");
  if (wl == nullptr || wl[0] == '\0') return FALSE;
  const char* env = getenv("PLAUDER_LAYER_SHELL");
  if (env != nullptr && env[0] != '\0') {
    return env[0] == '1' && gtk_layer_is_supported();
  }
  const char* desk = getenv("XDG_CURRENT_DESKTOP");
  if (desk != nullptr && strstr(desk, "KDE") != nullptr) return FALSE;
  return gtk_layer_is_supported();
#else
  return FALSE;
#endif
}

// The overlay must never take focus: the text goes into the window that has
// it. On Wayland a layer-shell surface with no keyboard interactivity; else
// a notification-type window that refuses focus.
static void setup_overlay(MyApplication* self, GtkWindow* window) {
  gtk_window_set_decorated(window, FALSE);
  gtk_window_set_resizable(window, FALSE);
  gtk_window_set_accept_focus(window, FALSE);
  gtk_window_set_focus_on_map(window, FALSE);
  gtk_window_set_skip_taskbar_hint(window, TRUE);
  gtk_window_set_skip_pager_hint(window, TRUE);
  gtk_window_set_keep_above(window, TRUE);
  gtk_window_set_type_hint(window, GDK_WINDOW_TYPE_HINT_NOTIFICATION);
  gtk_widget_set_size_request(GTK_WIDGET(window), kOverlayWidth, kOverlayHeight);
  gtk_window_set_default_size(window, kOverlayWidth, kOverlayHeight);

  // Transparent corners around the rounded pill.
  GdkScreen* screen = gtk_widget_get_screen(GTK_WIDGET(window));
  GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
  if (visual != nullptr) gtk_widget_set_visual(GTK_WIDGET(window), visual);
  gtk_widget_set_app_paintable(GTK_WIDGET(window), TRUE);

  self->layer = want_layer_shell();
#ifdef HAVE_LAYER_SHELL
  if (self->layer) {
    const char* remap = getenv("PLAUDER_PILL_REMAP");
    self->remap = remap == nullptr || remap[0] != '0';
    gtk_layer_init_for_window(window);
    gtk_layer_set_namespace(window, "plauder");
    gtk_layer_set_layer(window, GTK_LAYER_SHELL_LAYER_OVERLAY);
    gtk_layer_set_anchor(window, GTK_LAYER_SHELL_EDGE_BOTTOM, TRUE);
    gtk_layer_set_margin(window, GTK_LAYER_SHELL_EDGE_BOTTOM,
                         kOverlayBottomMargin);
    gtk_layer_set_keyboard_mode(window, GTK_LAYER_SHELL_KEYBOARD_MODE_NONE);
    gtk_layer_set_exclusive_zone(window, -1);
    // No monitor: the compositor picks the focused one on every map.
    gtk_layer_set_monitor(window, nullptr);
  }
#endif
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;
  // `plauder` alone = the background service with the overlay pill.
  // `plauder ui` = history and settings in a normal window.
  self->overlay = !has_arg(self->dart_entrypoint_arguments, "ui");
  if (self->overlay) {
    setup_overlay(self, window);
  } else {
    gtk_window_set_default_size(window, 520, 760);
  }

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  // The overlay's title is what the KWin and Kiri rules match on.
  gtk_window_set_title(window, self->overlay ? "plauder-pill" : "Plauder");

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  self->view = view;
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, self->overlay ? "#00000000" : "#151412");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlEngine* engine = fl_view_get_engine(view);
  self->window_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(engine), "plauder/window",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->window_channel,
                                            window_method_cb, self, nullptr);

  if (!self->overlay) gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_object(&self->window_channel);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
