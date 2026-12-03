# Vendored packages

## ar_flutter_plugin_plus

A copy of [ar_flutter_plugin_plus](https://pub.dev/packages/ar_flutter_plugin_plus) 1.1.3 (MIT),
without its example, tests and diagrams. The only change is `ios/Classes/JWTGenerator.swift`:

- audience `https://arcore.googleapis.com/` (Google's current ARCore API) instead of the
  legacy `https://arcorecloudanchor.googleapis.com/`, which gave `ERROR_NOT_AUTHORIZED`
- a standard JWT header (`typ: JWT`, `kid`) instead of `typ: service_account` plus extra fields
- the signed token is trimmed

Search for "Patched" to find the changes.
