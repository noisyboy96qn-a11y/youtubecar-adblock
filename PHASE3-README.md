# YouTubeCar Brave Adblock — Phase 3

## Locked source

Phase 3 starts from the exact Phase 2 APK the user tested on a physical phone.

- Repository: `noisyboy96qn-a11y/youtubecar-adblock`
- Source branch: `phase2/rebuild-from-phase1-baseline`
- Source workflow run: `51337573748`
- Artifact: `YoutubeCar-v17-BraveAdblock-Phase2`
- Phase 2 APK SHA-256: `1212b45750d63c351f22c93ef4ad8f2fd2c0e440110ba1b7014616ff97b81380`

Phase 3 has its own branch: `phase3/from-phase2-user-validated`. It does not modify `main` or the Phase 2 rollback branch.

## Scope

Phase 2 stored the current main-frame URL in one process-global reference. Phase 3 moves this context to a per-WebView store so two WebViews cannot overwrite each other's fallback source URL.

- A WeakHashMap holds weak WebView keys; the context store does not keep WebViews alive.
- All accesses are synchronized for callback concurrency.
- HTTP(S) top-level navigation updates the matching WebView's context.
- Non-HTTP(S) top-level navigation clears that WebView's old HTTP context.
- A request's Referer remains the preferred source URL when available.

No decision cache is introduced in this phase. Caching a block/allow decision without a complete, correct context key could break first-party exceptions or cross-site request handling.

## Regression tests

Standalone JVM tests run without an Android emulator and cover:
1. Context isolation between two WebViews.
2. Updating and clearing a WebView context.
3. Clearing stale HTTP context on file/data navigation.
4. Concurrent reads and writes across 24 WebViews.

## Frozen components

The packaging script starts from the exact Phase 2 APK and replaces only `classes4.dex` (plus APK signature metadata). It verifies byte-for-byte equality for:

- `assets/player-bridge.js` — existing Skip Ads implementation.
- `assets/brave-adblock-filters.txt` — exact Phase 2 filter payload.
- AndroidManifest.xml and baseline DEX 1–3.
- All three Brave JNI libraries.
- Every other APK entry.

Therefore this phase does not modify Skip Ads scripts/selectors/observers/polling/injection, JNI filtering logic, filter lists, Android Auto Projection, PlaybackService, MediaSession, WebView settings, bookmarks or UI.

## Build and validation

The dedicated Phase 3 GitHub Actions workflow:
- runs JVM context/isolation/concurrency tests;
- downloads the exact Phase 2 artifact and verifies its SHA-256;
- recompiles the Java adapter into DEX;
- verifies only the intended DEX entry changed;
- validates signature, ZIP integrity, zipalign and 16 KiB native-library offsets;
- uploads the Phase 3 candidate APK for physical-device testing.

The Phase 2 emulator smoke-test job previously failed while waiting for the hosted emulator to boot (`device not found`); that infrastructure timeout did not report an application crash. Phase 3 relies on deterministic JVM tests plus APK integrity checks, followed by physical-phone testing.

## Signing

The candidate uses a new temporary Phase 3 test key. Android will not install it as an update over an APK signed with another key. Back up app data before uninstalling the previous build. Do not use this temporary key for production distribution.
