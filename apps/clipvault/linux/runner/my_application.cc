#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

// Listen only to ownership notifications for the standard clipboard, not
// selection text or the separate PRIMARY selection.
static void owner_changed(GtkClipboard*, GdkEventOwnerChange*,
                          FlMethodChannel* channel) {
  fl_method_channel_invoke_method(channel, "changed", nullptr, nullptr, nullptr,
                                  nullptr);
}

static void native_call(FlMethodChannel* channel, FlMethodCall* call, gpointer) {
  if (g_strcmp0(fl_method_call_get_name(call), "watch") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }

  FlValue* args = fl_method_call_get_args(call);
  bool success = false;
  if (args && fl_value_get_type(args) == FL_VALUE_TYPE_BOOL) {
    GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
    if (clipboard) {
      // Only one handler per channel. GTK also disconnects it automatically
      // when the engine drops the channel.
      g_signal_handlers_disconnect_by_data(clipboard, channel);
      success = !fl_value_get_bool(args) ||
                g_signal_connect_object(clipboard, "owner-change",
                                        G_CALLBACK(owner_changed), channel,
                                        GConnectFlags(0)) != 0;
    }
  }
  g_autoptr(FlValue) result = fl_value_new_bool(success);
  fl_method_call_respond_success(call, result, nullptr);
}

static constexpr gint kMaxPngBytes = 4 * 1024 * 1024;

// Keep the call alive while the current clipboard owner supplies its bytes.
static void receive_png(GtkClipboard*, GtkSelectionData* data, gpointer user) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(user);
  const gint size = gtk_selection_data_get_length(data);
  if (size > kMaxPngBytes) {
    fl_method_call_respond_error(call, "too_large", "PNG exceeds 4 MiB.",
                                 nullptr, nullptr);
  } else if (size <= 0 || gtk_selection_data_get_format(data) != 8 ||
             !gtk_selection_data_get_data(data)) {
    fl_method_call_respond_error(call, "read", "Cannot read PNG.", nullptr,
                                 nullptr);
  } else {
    g_autoptr(FlValue) png =
        fl_value_new_uint8_list(gtk_selection_data_get_data(data), size);
    fl_method_call_respond_success(call, png, nullptr);
  }
}

static void receive_targets(GtkClipboard* clipboard, GdkAtom* targets,
                            gint count, gpointer user) {
  g_autoptr(FlMethodCall) call = FL_METHOD_CALL(user);
  const GdkAtom png = gdk_atom_intern_static_string("image/png");
  for (gint i = 0; i < count; ++i) {
    if (targets[i] == png) {
      gtk_clipboard_request_contents(clipboard, png, receive_png,
                                     g_object_ref(call));
      return;
    }
  }
  fl_method_call_respond_success(call, nullptr, nullptr);
}

// Serve encoded bytes from memory only while we own CLIPBOARD. Do not ask
// GTK to store this selection in a clipboard manager when the app exits.
static void supply_png(GtkClipboard*, GtkSelectionData* data, guint,
                       gpointer user) {
  FlValue* png = static_cast<FlValue*>(user);
  gtk_selection_data_set(data, gtk_selection_data_get_target(data), 8,
                         fl_value_get_uint8_list(png),
                         static_cast<gint>(fl_value_get_length(png)));
}

static void release_png(GtkClipboard*, gpointer user) {
  fl_value_unref(static_cast<FlValue*>(user));
}

static void picture_call(FlMethodChannel*, FlMethodCall* call, gpointer) {
  GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  const gchar* method = fl_method_call_get_name(call);
  if (!clipboard) {
    fl_method_call_respond_error(call, "unavailable", "No clipboard.", nullptr,
                                 nullptr);
  } else if (g_strcmp0(method, "read") == 0) {
    gtk_clipboard_request_targets(clipboard, receive_targets, g_object_ref(call));
  } else if (g_strcmp0(method, "write") == 0) {
    FlValue* png = fl_method_call_get_args(call);
    if (!png || fl_value_get_type(png) != FL_VALUE_TYPE_UINT8_LIST ||
        fl_value_get_length(png) == 0 || fl_value_get_length(png) > kMaxPngBytes) {
      fl_method_call_respond_error(call, "invalid", "Invalid PNG size.", nullptr,
                                   nullptr);
      return;
    }
    static gchar mime[] = "image/png";
    const GtkTargetEntry target = {mime, 0, 0};
    if (!gtk_clipboard_set_with_data(clipboard, &target, 1, supply_png,
                                     release_png, fl_value_ref(png))) {
      fl_value_unref(png);
      fl_method_call_respond_error(call, "write", "Cannot copy PNG.", nullptr,
                                   nullptr);
      return;
    }
    fl_method_call_respond_success(call, nullptr, nullptr);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
  }
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  gtk_window_set_default_size(window, 1280, 720);

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, "ClipVault");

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

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_autoptr(FlMethodChannel) channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "clipvault/native", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, native_call, nullptr,
                                            nullptr);

  g_autoptr(FlMethodChannel) picture = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "clipvault/picture", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(picture, picture_call, nullptr,
                                            nullptr);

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

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);
  g_set_application_name("ClipVault");

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
