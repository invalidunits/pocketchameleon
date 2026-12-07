# Vendored packages

## ar_flutter_plugin_plus

A copy of [ar_flutter_plugin_plus](https://pub.dev/packages/ar_flutter_plugin_plus) 1.1.3 (MIT),
without its example, tests and diagrams. The only change is `ios/Classes/JWTGenerator.swift`:

- audience `https://arcore.googleapis.com/` (Google's current ARCore API) instead of the
  legacy `https://arcorecloudanchor.googleapis.com/`, which gave `ERROR_NOT_AUTHORIZED`
- a standard JWT header (`typ: JWT`, `kid`) instead of `typ: service_account` plus extra fields
- the signed token is trimmed

Search for "Patched" to find the changes.

Android (`android/src/main/kotlin/.../CloudAnchorHandler.kt` and `AndroidARView.kt`):

- hosting and resolving use ARCore's `hostCloudAnchorAsync` / `resolveCloudAnchorAsync`
  callbacks. The original polled `Frame.updatedAnchors` from the UI thread, could miss the
  frame where the task finished, and then showed "hosting" forever
- the upload error message names the anchor, `(anchor <name>)`
- taps on a node send `onNodeTap` (like iOS) instead of `onPlaneOrPointTap`. The tap ray is
  tested against the node's model bounding box (`ModelRenderer.getModelBounds`, computed when
  the model loads), or within `NODE_PICK_RADIUS` of its origin until then. The original Android
  view never reported node taps

Dart (`lib/managers/ar_session_manager.dart`): `ARSessionManager.onErrorReceived` lets the
app react to native errors (the default snackbar is still shown). The iOS upload error also
names the anchor.

Faster, sturdier anchor setup:

- `ARSessionManager.estimateHostingQuality()` (both platforms) returns ARCore's
  feature-map quality for hosting at the current camera pose: 0 insufficient, 1 sufficient,
  2 good, -1 unknown. The app waits for it before uploading an anchor
- iOS: hosting or resolving that can't even start (ARCore throws) is reported through
  `onError` ("Error uploading anchor, could not start: … (anchor <name>)" / "Error downloading
  anchor, could not start: …") instead of only being printed, so the app can retry
- `downloadAnchor` now answers its method call on both platforms
