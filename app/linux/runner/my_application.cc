#include "my_application.h"

#include <libayatana-appindicator/app-indicator.h>
#include <string.h>

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  AppIndicator* indicator;
  FlMethodChannel* desktop_channel;
  gboolean hide_on_close;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static void present_window(MyApplication* self) {
  if (self->window == NULL) return;
  gtk_widget_show(GTK_WIDGET(self->window));
  gtk_window_present(self->window);
}

static void on_menu_show(GtkMenuItem* item, gpointer user_data) {
  (void)item;
  present_window(MY_APPLICATION(user_data));
}

static void on_menu_quit(GtkMenuItem* item, gpointer user_data) {
  (void)item;
  g_application_quit(G_APPLICATION(user_data));
}

static void rebuild_menu(MyApplication* self, const gchar* open_label,
                         const gchar* quit_label) {
  if (self->indicator == NULL) return;
  GtkWidget* menu = gtk_menu_new();
  GtkWidget* open_item = gtk_menu_item_new_with_label(open_label);
  GtkWidget* quit_item = gtk_menu_item_new_with_label(quit_label);
  g_signal_connect(open_item, "activate", G_CALLBACK(on_menu_show), self);
  g_signal_connect(quit_item, "activate", G_CALLBACK(on_menu_quit), self);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), open_item);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu), quit_item);
  gtk_widget_show_all(menu);
  app_indicator_set_menu(self->indicator, GTK_MENU(menu));
}

static gchar* tray_icon_path(void) {
  g_autofree gchar* exe = g_file_read_link("/proc/self/exe", NULL);
  if (exe == NULL) return NULL;
  g_autofree gchar* dir = g_path_get_dirname(exe);
  return g_build_filename(dir, "data", "flutter_assets", "assets", "tray.png",
                          NULL);
}

static void setup_tray(MyApplication* self) {
  g_autofree gchar* icon = tray_icon_path();
  const gboolean have_icon =
      icon != NULL && g_file_test(icon, G_FILE_TEST_EXISTS);
  // The constructor is the supported way to pass the category enum. The
  // header marks it deprecated, and this build fails on that warning.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
  self->indicator = app_indicator_new(
      APPLICATION_ID, have_icon ? icon : "network-transmit",
      APP_INDICATOR_CATEGORY_APPLICATION_STATUS);
#pragma clang diagnostic pop
  if (self->indicator == NULL) return;
  app_indicator_set_status(self->indicator, APP_INDICATOR_STATUS_ACTIVE);
  app_indicator_set_title(self->indicator, "selfbox");
  if (have_icon) app_indicator_set_icon_full(self->indicator, icon, "selfbox");
  rebuild_menu(self, "Open", "Quit");
}

static gboolean on_window_delete(GtkWidget* widget, GdkEvent* event,
                                 gpointer user_data) {
  (void)event;
  MyApplication* self = MY_APPLICATION(user_data);
  if (!self->hide_on_close || self->indicator == NULL) return FALSE;
  gtk_widget_hide(widget);
  return TRUE;
}

static const gchar* menu_string(FlValue* args, const gchar* key,
                                const gchar* fallback) {
  if (args == NULL || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return fallback;
  }
  FlValue* value = fl_value_lookup_string(args, key);
  if (value == NULL || fl_value_get_type(value) != FL_VALUE_TYPE_STRING) {
    return fallback;
  }
  return fl_value_get_string(value);
}

static void desktop_method_call(FlMethodChannel* channel,
                                FlMethodCall* method_call, gpointer user_data) {
  (void)channel;
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlValue) result = NULL;

  if (strcmp(method, "hideOnClose") == 0) {
    gboolean want = FALSE;
    if (args != NULL && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL) {
      want = fl_value_get_bool(args);
    }
    if (want && self->indicator == NULL) want = FALSE;
    self->hide_on_close = want;
    result = fl_value_new_bool(self->hide_on_close);
  } else if (strcmp(method, "setMenu") == 0) {
    rebuild_menu(self, menu_string(args, "open", "Open"),
                 menu_string(args, "quit", "Quit"));
    result = fl_value_new_null();
  } else if (strcmp(method, "show") == 0) {
    present_window(self);
    result = fl_value_new_null();
  } else if (strcmp(method, "quit") == 0) {
    g_application_quit(G_APPLICATION(self));
    result = fl_value_new_null();
  } else {
    fl_method_call_respond_not_implemented(method_call, NULL);
    return;
  }
  fl_method_call_respond_success(method_call, result, NULL);
}

static void register_desktop_channel(MyApplication* self, FlView* view) {
  FlEngine* engine = fl_view_get_engine(view);
  FlBinaryMessenger* messenger = fl_engine_get_binary_messenger(engine);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->desktop_channel =
      fl_method_channel_new(messenger, "selfbox/desktop", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->desktop_channel,
                                            desktop_method_call, self, NULL);
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  if (self->window != NULL) {
    present_window(self);
    return;
  }

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;
  gtk_window_set_default_size(window, 1280, 720);

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, "selfbox");
  g_signal_connect(window, "delete-event", G_CALLBACK(on_window_delete), self);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  // Impeller on Linux (OpenGL ES) still mis-composites semi-transparent ink
  // overlays. Skia is the stable desktop renderer; opt back in with
  // FLUTTER_ENGINE_SWITCHES=--enable-impeller.
  fl_dart_project_set_enable_impeller(project, FALSE);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Opaque content clear colour (not #00000000). Window visual / CSD /
  // opaque-region stay at the Flutter/GTK defaults so GNOME can composite
  // the shadow correctly when the window is moved.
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
  register_desktop_channel(self, view);
  setup_tray(self);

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
  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  g_clear_object(&self->desktop_channel);
  g_clear_object(&self->indicator);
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

  // One process per session: a second launch (autostart plus a manual click)
  // presents the window that is already running.
  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_DEFAULT_FLAGS, nullptr));
}
