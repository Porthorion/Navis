// The GApplication id is only reachable through FFI; export a stub where
// dart:ffi is missing (web) so importers still compile.
export 'linux_runtime_app_id_stub.dart'
    if (dart.library.ffi) 'linux_runtime_app_id_real.dart';
