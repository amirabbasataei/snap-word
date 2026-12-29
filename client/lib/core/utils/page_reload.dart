/// Reloads the browser page; does nothing outside the web build.
library;

export 'page_reload_stub.dart'
    if (dart.library.js_interop) 'page_reload_web.dart';
