#include "my_application.h"
#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <unistd.h>

#include <flutter_linux/flutter_linux.h>
#include <glib-unix.h>
#include <glib/gstdio.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif
#include <gdk-pixbuf/gdk-pixbuf.h>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static gchar* resolve_app_icon_path() {
  g_autofree gchar* executable_path = g_file_read_link("/proc/self/exe", nullptr);
  if (executable_path == nullptr) {
    return nullptr;
  }
  g_autofree gchar* executable_dir = g_path_get_dirname(executable_path);
  g_autofree gchar* bundled_icon_path =
      g_build_filename(executable_dir, "data", "flutter_assets", "lib", "src",
                       "icon", "Navis_App_Icon.png", nullptr);
  if (g_file_test(bundled_icon_path, G_FILE_TEST_EXISTS)) {
    return g_strdup(bundled_icon_path);
  }
  return nullptr;
}

static void storage_capacity_call(FlMethodChannel* channel, FlMethodCall* call,
                                  gpointer user_data) {
  g_autoptr(FlMethodResponse) response = nullptr;
  if (g_strcmp0(fl_method_call_get_name(call), "freeBytes") != 0) {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  } else {
    FlValue* args = fl_method_call_get_args(call);
    FlValue* path = fl_value_get_type(args) == FL_VALUE_TYPE_MAP
                        ? fl_value_lookup_string(args, "path") : nullptr;
    struct statvfs stats;
    g_autoptr(FlValue) bytes =
        path != nullptr && fl_value_get_type(path) == FL_VALUE_TYPE_STRING &&
                statvfs(fl_value_get_string(path), &stats) == 0
            ? fl_value_new_int(static_cast<int64_t>(stats.f_bavail) * stats.f_frsize)
            : fl_value_new_null();
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(bytes));
  }
  fl_method_call_respond(call, response, nullptr);
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

static gboolean exit_cb(gpointer user_data) { _exit(0); }

// DesktopWindowController._persistThenClose saves the playback state before the
// window closes. Tearing the engine down while libmpv still runs crashes: its
// threads call back into a stopped Dart VM. GTK normally hands copied text to
// the clipboard manager at shutdown, which _exit skips.
static void window_destroy_cb(GtkWidget* window, gpointer user_data) {
  // GTK waits 10 s for a manager that hangs, and the music would go on.
  g_timeout_add_seconds(2, exit_cb, nullptr);
  gtk_clipboard_store(gtk_clipboard_get(GDK_SELECTION_CLIPBOARD));
  _exit(0);
}

// Logging out sends SIGTERM: close the window, so the state is saved. The
// handler runs once: if that save hangs, a second SIGTERM ends the app.
static gboolean sigterm_cb(gpointer window) {
  gtk_window_close(GTK_WINDOW(window));
  return G_SOURCE_REMOVE;
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  g_signal_connect(window, "destroy", G_CALLBACK(window_destroy_cb), nullptr);
  g_unix_signal_add(SIGTERM, sigterm_cb, window);

  // Register the bundled icon directory in the GTK icon theme search path.
  // This lets gtk_window_set_icon_name() resolve the icon name from the bundle's
  // data/icons/hicolor/*/apps/<icon>.png, which is also the path that
  // Wayland compositors query when the app-id matches an installed .desktop
  // file's Icon= field.
  g_autofree gchar* exe_path = g_file_read_link("/proc/self/exe", nullptr);
  if (exe_path != nullptr) {
    g_autofree gchar* exe_dir = g_path_get_dirname(exe_path);
    g_autofree gchar* icons_dir =
        g_build_filename(exe_dir, "data", "icons", nullptr);
    if (g_file_test(icons_dir, G_FILE_TEST_IS_DIR)) {
      GtkIconTheme* theme = gtk_icon_theme_get_default();
      gtk_icon_theme_prepend_search_path(theme, icons_dir);
      gtk_window_set_icon_name(window, NAVIS_ICON_NAME);
    }
  }

  // Fallback: load the PNG directly from flutter_assets (works on X11 even
  // when the icons/hicolor/ directory is not present, e.g. during `flutter
  // run` before the bundle has been fully assembled).
  g_autofree gchar* app_icon_path = resolve_app_icon_path();
  if (app_icon_path != nullptr) {
    g_autoptr(GError) icon_error = nullptr;
    g_autoptr(GdkPixbuf) app_icon =
        gdk_pixbuf_new_from_file(app_icon_path, &icon_error);
    if (app_icon != nullptr) {
      gtk_window_set_icon(window, app_icon);
    } else if (icon_error != nullptr) {
      g_warning("Unable to load app icon from %s: %s", app_icon_path,
                icon_error->message);
    }
  }

  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland assume the header bar will work (may need changing
  // if future cases occur).
  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, NAVIS_APP_NAME);
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, NAVIS_APP_NAME);
  }

  gtk_window_set_default_size(window, 1440, 900);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));
  g_autoptr(FlStandardMethodCodec) capacity_codec = fl_standard_method_codec_new();
  // Lives as long as the app: disposing a channel unregisters its handler.
  FlMethodChannel* capacity_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "com.navis.app/storage_capacity", FL_METHOD_CODEC(capacity_codec));
  fl_method_channel_set_method_call_handler(capacity_channel, storage_capacity_call,
                                           nullptr, nullptr);

  gtk_widget_grab_focus(GTK_WIDGET(view));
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

// Creates [dir] (leaf mode 0700, missing parents 0755) or exits: a sidecar must
// never fall back to the stable app's shared dirs. With [strict] the leaf must
// be a real directory owned by this user, not a symlink (shared /tmp).
static void make_private_dir_or_exit(const gchar* dir, bool strict) {
  g_autofree gchar* parent = g_path_get_dirname(dir);
  struct stat st;
  if (g_mkdir_with_parents(parent, 0755) != 0 ||
      (g_mkdir(dir, 0700) != 0 && errno != EEXIST) ||
      (strict ? lstat(dir, &st) : stat(dir, &st)) != 0 ||
      !S_ISDIR(st.st_mode) || (strict && st.st_uid != geteuid())) {
    fprintf(stderr,
            "%s: cannot use %s as a private directory (missing, not a "
            "directory, a symlink or not owned by you); refusing to start "
            "instead of sharing the Navis dirs.\n",
            APPLICATION_ID, dir);
    exit(EXIT_FAILURE);
  }
}

// A sidecar app id (Navis Dev) must not share the stable app's data, cache or
// temp files. path_provider falls back to $XDG_DATA_HOME/<exe name> (and the
// cache twin) when that dir exists, and the exe is "navis" in both, so a dev
// launch would open the stable install's database unless
// $XDG_DATA_HOME/<app id> and $XDG_CACHE_HOME/<app id> exist first. Temp files
// (rolling cache, update staging) are swept by path, so give each id its own
// $TMPDIR/<app id>. The stable id is left untouched.
static void isolate_sidecar_dirs() {
  if (g_strcmp0(APPLICATION_ID, "com.navis.app.navis") == 0) {
    return;
  }
  g_autofree gchar* data_dir =
      g_build_filename(g_get_user_data_dir(), APPLICATION_ID, nullptr);
  make_private_dir_or_exit(data_dir, false);
  g_autofree gchar* cache_dir =
      g_build_filename(g_get_user_cache_dir(), APPLICATION_ID, nullptr);
  make_private_dir_or_exit(cache_dir, false);

  // A relaunch (self-update) inherits TMPDIR; do not nest it a level deeper.
  g_autofree gchar* tmp_base = g_path_get_basename(g_get_tmp_dir());
  if (g_strcmp0(tmp_base, APPLICATION_ID) == 0) {
    return;
  }
  g_autofree gchar* tmp_dir =
      g_build_filename(g_get_tmp_dir(), APPLICATION_ID, nullptr);
  make_private_dir_or_exit(tmp_dir, true);
  g_setenv("TMPDIR", tmp_dir, TRUE);
}

MyApplication* my_application_new() {
  isolate_sidecar_dirs();
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
