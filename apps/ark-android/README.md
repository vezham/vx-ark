# Vezham Ark for Android

[Roadmap and phase goals](../../vx/goals/ark-android.md) · [Upstream sync log](../../vx/TODO/ark-sync-log.md#search-android)

The Android client is a native Kotlin and Jetpack Compose app using Android System WebView. Phones, tablets and foldables share one app. With the sidebar enabled, a window at least 700 dp wide and 500 dp tall shows tabs alongside the page. The layout responds to window size.

## Development

Open `apps/ark-android` in Android Studio, or use JDK 17 with Android SDK Platform 35 and set `ANDROID_HOME` to your SDK directory. Gradle also supports `sdk.dir` in an untracked `local.properties` here. The checked-in wrapper downloads Gradle and Maven dependencies on first use.

Run these commands from the workspace root.

```sh
pnpm nx run ark-android:build
pnpm nx run ark-android:test
pnpm nx run ark-android:lint
```

The debug APK is `apps/ark-android/app/build/outputs/apk/debug/app-debug.apk`. With one Android 8.0 or later device or emulator connected, run `pnpm nx run ark-android:install-debug` and open **Ark**. The application ID is `app.vezham.ark`. No signing credentials are needed for debug builds.

## Testing on the mini

1. Build, run the JVM tests and lint, then install on a phone emulator. Try the launcher shortcuts, address bar, navigation, tab switching, a pinned tab, and reopening the app after process termination.
2. Resize to a tablet or an unfolded device. Check sidebar visibility, selected tab, scroll position and back navigation across the transition.
3. Try a private tab with a signed-in test site. Check that regular cookies stay separate and that closing the last private tab clears its session. With the lock enabled, background the app and return. Cancel authentication, then repeat with no device credential available. The private page should stay locked in both cases. Confirm that a successful authentication restores access. WebViews without profile isolation should decline to open private tabs. Private downloads and site location access are disabled.
4. On an HTTPS test origin, check both approval and denial of camera and microphone requests. The Android system permission and site decision must both allow access.
5. Use a dedicated disposable folder for sync. Check read and write results, revoke folder access, and verify the error in Settings. Check that private tabs never appear in exported files.

## Folder sync

Folder sync is off by default. **Settings → Folder sync** uses Android's folder picker and Search's JSON format for tabs, pins, bookmarks and settings. Use a dedicated folder since the app updates files in it. This client does not implement Ark's Apple sync format or its full Spaces model.

For a debug build, run `adb logcat -s ArkFolderSync` to see read and write outcomes. These messages omit page titles, URLs, folder paths and provider exception text.

## Source and attribution

The [upstream sync log](../../vx/TODO/ark-sync-log.md#search-android) tracks the initial [Search-Android](https://github.com/driceroland/Search-Android) import and subsequent reviews. The community port was contributed by [lymanballif](https://github.com/lymanballif). The [MIT license and copyright notice](app/src/main/assets/Search-Android-LICENSE.txt) are bundled with the app and available in **Settings → About Vezham Ark**.

The app lives under [app/src/main/java/app/vezham/ark](app/src/main/java/app/vezham/ark). Start in `MainActivity.kt`. The `browser` package owns tabs and sessions, `engine` integrates WebView, `data` handles local storage and folder sync, and `ui` contains the Compose screens.
