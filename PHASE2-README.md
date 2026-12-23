# YouTubeCar Brave Adblock — Phase 2

## Locked input

This phase is rebuilt from the exact Phase 1 APK, not from the original YouTubeCar APK and not from either Phase 3/SkipFix candidate.

- Phase 1 artifact run: `51319061343`
- Artifact name: `YoutubeCar-v17-BraveAdblock-POC`
- APK SHA-256: `5bfd1d23560b7e8f6b23edfd7279537be896c7dc87c4066b9773cf6e014013a6`
- `assets/player-bridge.js` SHA-256: `8ada4ad2dac29ecf442dd9117e31b45c33c743ce2a723fd1697932893a391143`
- `assets/brave-adblock-filters.txt` SHA-256: `18bcc952024713a145487a77e722354b7e97848bbf146731f66e795ea6076323`

## Phase 2 scope

1. Replace the per-request Rust engine mutex with an immutable `Arc<Engine>` and a short-lived registry `RwLock`.
2. Add JNI initialization from a UTF-8 byte array to avoid constructing an intermediate Java String for the full filter asset.
3. Preserve main-frame URL context when WebView omits Referer.
4. Improve request-type classification using Sec-Fetch-Dest, Sec-Fetch-Mode, Accept and URL extensions.
5. Add bounded retry after initialization failure and low-cost atomic request counters.
6. Reuse the exact filter asset from Phase 1. No filter-list refresh or ruleset change is part of this phase.

The Phase 1 caller's return contract remains: `1=block`, `0=allow`, `-1=engine unavailable/error`; the existing domain matcher remains the fallback for `-1`.

## Explicitly frozen

- `assets/player-bridge.js` and all Skip Ads behavior.
- BrowserClient page-finished script injection and existing Smali request/fallback path.
- AndroidManifest.xml, YTCarService / Android Auto Projection.
- PlaybackService, MediaSession and phone media playback behavior.
- WebView settings, UI, bookmarks and unrelated features.
- Baseline DEX 1–3 and all other APK entries.

The package script verifies untouched APK entries byte-for-byte. Only `classes4.dex` and the three `libbrave_adblock_jni.so` ABI entries may differ (plus APK signature metadata).

## Build and checks

The dedicated workflow:
- downloads the exact Phase 1 artifact and verifies its SHA-256;
- runs Rust formatting, host tests and Clippy;
- builds arm64-v8a, armeabi-v7a and x86_64 JNI libraries with 16 KiB page compatibility;
- rebuilds the Java adapter DEX;
- verifies frozen assets and all untouched APK entries;
- verifies native library ZIP storage/alignment, APK signature and ZIP integrity;
- uploads a Phase 2 APK candidate;
- runs a non-blocking Android Emulator install/launch/engine-init smoke test.

A successful CI build is not a substitute for physical-phone tests of YouTube playback, pre-roll/mid-roll ads, Skip Ads, phone media playback and Android Auto.

## Signing

The APK candidate is signed with a temporary test key. It cannot update an installation signed with a different key. Back up app data before uninstalling an earlier build to install this test candidate. Do not use the temporary key for production releases.

The Phase 1 artifact currently has a finite Actions retention period. If it expires, the locked Phase 1 APK must be uploaded again as a source artifact before rebuilding.
