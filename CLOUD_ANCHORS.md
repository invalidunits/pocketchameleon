# Shared AR with ARCore Cloud Anchors

The **Shared AR** screen (lobby → START GAME, once every player is at the lobby) uses
[ar_flutter_plugin_plus](https://pub.dev/packages/ar_flutter_plugin_plus), which
calls Google's ARCore Cloud Anchor API on both Android and iOS.

How it works:

1. The first player to tap a surface hosts that spot as a cloud anchor. Its id
   goes to the match server (`setCloudAnchor`).
2. Everyone else gets the id from the server and resolves the anchor, so every
   phone agrees on the same physical spot and orientation.
3. Object positions are sent relative to the anchor (`placeObject`), and each
   phone attaches the objects to its own copy of the anchor.

The anchor icon in the app bar hosts a new anchor, which replaces the match's
current one and clears every object.

## One-time Google Cloud setup

Nothing below can be done from the code: it needs your Google account.

1. In the [Google Cloud Console](https://console.cloud.google.com), create or pick
   a project and enable the
   [ARCore API](https://console.cloud.google.com/apis/library/arcore.googleapis.com).
   The plugin is a local copy in `packages/ar_flutter_plugin_plus` whose iOS token
   now targets this API (`https://arcore.googleapis.com/`); see `packages/README.md`.
2. **Android (API key, no SHA-1 needed):**
   - APIs & Services → Credentials → Create credentials → **API key**. Under API
     restrictions you can limit it to the ARCore API. Leave *Application
     restrictions* at *None*: restricting to Android apps would need the SHA-1 again.
   - Add it to `android/local.properties` (git-ignored, one per machine):
     ```
     arcore.apiKey=AIza...your key...
     ```
     Or set the `ARCORE_API_KEY` environment variable before building. Gradle puts it
     into the `com.google.android.ar.API_KEY` entry in `AndroidManifest.xml`.
   - Without it the build still works, but prints a warning, and hosting/resolving
     fail with `ERROR_NOT_AUTHORIZED`.
   - Limits: API-key auth only allows anchors that live 1 day (what the app asks
     for), and the key can be read from the APK, so don't publish builds that
     contain it.
   - Alternative: keyless OAuth instead (Android OAuth client with package name
     `com.example.pocketchameleon` and your signing SHA-1) lifts the 1-day limit.
     To use it, remove the `API_KEY` meta-data from the manifest.
3. **iOS (service account):**
   - Credentials → Create credentials → Service account. Give it the role
     *Service Account Token Creator*.
   - Open the account → Keys → Add key → JSON. Rename the download to
     `cloudAnchorKey.json`.
   - Put it in `ios/Runner/`, then in Xcode right-click **Runner** → *Add Files to
     "Runner"…* → select it with the **Runner** target ticked. It must be in the
     app bundle; Flutter assets don't count.
   - It is git-ignored. Don't commit it: anyone with it can use your project's
     quota.

- If iOS still shows `ERROR_NOT_AUTHORIZED`: check that the ARCore API is enabled
     in the **same** project as the service account (`project_id` in the JSON), and
     that the app was rebuilt after the key was added. The token lasts 1 hour from
     when the AR screen opens; reopen the screen after that.

Hosted anchors last 1 day (`_anchorTtlDays` in `lib/game/shared_ar_screen.dart`),
which is plenty for a match.

## Tips for testing

- Use two physical devices: ARCore and ARKit don't run in emulators or simulators.
- Before tapping to host, move the phone slowly around the spot for a few seconds.
  Hosting fails with `ERROR_HOSTING_DATASET_PROCESSING_FAILED` if ARCore hasn't
  seen it from enough angles.
- To resolve, the second player points at the same spot from roughly where the
  host stood, and moves around it slowly.
- Errors from the plugin (for example `ERROR_NOT_AUTHORIZED`, which means the
  setup above is wrong) show up as a snackbar at the bottom of the screen.
- Release builds: the plugin's docs say shrinking can break auth. If you turn on
  `minifyEnabled` or `shrinkResources`, keep `com.google.android.gms.auth.**`,
  `com.google.android.gms.common.**` and `com.google.android.gms.tasks.**` in ProGuard.

Every player hides `assets/models/guy.glb`. It faces along the surface normal with its back on the surface: upright on walls, lying on its back on floors (see `_hiderPose` in `lib/game/shared_ar_screen.dart`).
