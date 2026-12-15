import 'dart:convert';
import 'dart:ffi';

// Same approach as path_provider_linux's get_application_id_real.dart:
//   GApplication* g_application_get_default();
//   const gchar* g_application_get_application_id(GApplication*);
// Read as raw bytes so this needs no direct package:ffi dependency.
typedef _GetDefaultC = IntPtr Function();
typedef _GetDefaultDart = int Function();
typedef _GetIdC = Pointer<Uint8> Function(IntPtr);
typedef _GetIdDart = Pointer<Uint8> Function(int);

/// The runtime GApplication id (the runner's `APPLICATION_ID`, e.g.
/// `com.navis.app.navis.dev`), or null when there is no GApplication, libgio
/// is missing or the platform is not Linux. Callers treat null as the default
/// id, so a failed lookup never changes stock behaviour.
String? linuxRuntimeApplicationId() {
  try {
    final gio = DynamicLibrary.open('libgio-2.0.so.0');
    final app = gio.lookupFunction<_GetDefaultC, _GetDefaultDart>(
      'g_application_get_default',
    )();
    if (app == 0) {
      return null;
    }
    final id = gio.lookupFunction<_GetIdC, _GetIdDart>(
      'g_application_get_application_id',
    )(app);
    if (id == nullptr) {
      return null;
    }
    var length = 0;
    while (id[length] != 0) {
      length++;
    }
    return utf8.decode(id.asTypedList(length), allowMalformed: true);
  } on Object {
    // ponytail: no libgio/symbol means no GApplication to name; the default
    // identity is the correct answer, so there is nothing to surface.
    return null;
  }
}
