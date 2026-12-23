# YouTubeCar APK reverse-engineering and Brave adblock integration audit

## Input and verification
- Input: `YoutubeCar-v17-Personal-PhoneMedia-Unlocked.apk`
- GitHub source: `noisyboy96qn-a11y/youtubecar-adblock`, branch `main`
- APK byte size: 12,994,398
- SHA-256: `3f2f1e8347b24ea9eb28b0c5897a492f35362221e9ebe10803776653a3a93e88`
- Decode: Apktool decode completed successfully.
- APK was not rebuilt, resigned, or modified.

## Package / platform
- Package: `com.ltdat.ytcar`
- Version name: `0.1.1`
- Version code: `1`
- minSdk: 28 (Android 9)
- targetSdk: 36
- compileSdk: 37
- DEX payload: 3 DEX files, represented by `smali`, `smali_classes2`, `smali_classes3`
- Decompiled Smali files: 6,318
- Native libraries: none (`lib/**/*.so` absent)

## Main app components
- `com.otonoj1301.ytcar.MainActivity`
- `com.otonoj1301.ytcar.ui.PlayerScreen`
- `com.otonoj1301.ytcar.ui.PlaybackWebView` — subclass of `android.webkit.WebView`
- `com.otonoj1301.ytcar.ui.PlayerScreen$BrowserClient` — subclass of `WebViewClient`
- `com.otonoj1301.ytcar.ui.PlayerScreen$ChromeClient` — subclass of `WebChromeClient`
- `com.otonoj1301.ytcar.media.PlaybackService` — media session / foreground media playback
- `com.otonoj1301.ytcar.car.YTCarService` — Android Auto projection service
- `com.otonoj1301.ytcar.mod.MediaButtonHelper` — media button logic and current static domain-blocking helper

Manifest declares both Android Auto projection categories:
- `com.google.android.gms.car.category.CATEGORY_PROJECTION`
- `com.google.android.gms.car.category.CATEGORY_PROJECTION_OEM`

Relevant media configuration:
- `FOREGROUND_SERVICE_MEDIA_PLAYBACK` permission
- `PlaybackService` declares `foregroundServiceType="mediaPlayback"`
- WebView `setMediaPlaybackRequiresUserGesture(false)`

## WebView configuration and request hook
`PlayerScreen.configureWeb()` configures a custom `PlaybackWebView` and:
- Enables JavaScript and DOM storage.
- Enables wide viewport / overview mode.
- Allows media playback without a user gesture.
- Disables file access and content access.
- Enables third-party cookies.
- Sets the custom `BrowserClient` and `ChromeClient`.
- Uses AndroidX WebKit document-start script support when available.
- Registers `YTCarBridge` using `WebViewCompat.addWebMessageListener` with an origin rule of `*`.

The current network interception path is:
`BrowserClient.shouldInterceptRequest(WebView, WebResourceRequest)` -> `MediaButtonHelper.shouldInterceptAd(WebResourceRequest)` -> empty `WebResourceResponse` on match, otherwise `super.shouldInterceptRequest()`.

## Existing network blocking implementation
`MediaButtonHelper.shouldInterceptAd()` lowercases the request URL and performs substring checks for:
- `doubleclick.net`
- `googlesyndication.com`
- `googleadservices.com`
- `adservice.google.`

A match returns a zero-byte `text/plain; charset=utf-8` `WebResourceResponse`. There is no evidence in this APK of an ABP/EasyList parser, filter-list manager, native adblock engine, or bundled native `.so`.

## Existing YouTube JavaScript ad behaviour
`assets/player-bridge.js` is 1,125 lines. Its YTCar Mod enhancement block:
- Hides known YouTube promoted/ad-slot and ad-overlay selectors.
- Detects `.ad-showing` / `.ad-interrupting` on the YouTube player.
- Attempts to click `.ytp-ad-skip-button`, `.ytp-ad-skip-button-modern`, `.ytp-skip-ad-button`, and buttons whose class contains `skip`.
- Mutes the video during detected ads.
- Attempts to seek the video to approximately its end when duration and ready-state checks allow.
- Restores audio and resumes playback afterwards in foreground mode.
- Runs the YouTube checks on a 250 ms interval.

The bridge script is read from APK assets and appended to JavaScript evaluated by `BrowserClient.onPageFinished()`. The currently registered document-start script is the Facebook layout helper, not the YouTube player bridge. Thus the current YouTube ad handling is a page-level DOM/player enhancement in addition to the four-domain network block.

## Brave Rust integration assessment
1. The most direct network insertion point is `MediaButtonHelper.shouldInterceptAd()`. Replace static domain matching with a native `adblock-rust` decision and preserve the current domain list as an emergency fallback.
2. Keep request interception in `BrowserClient.shouldInterceptRequest()`. It is already connected and can map engine decisions to `WebResourceResponse`.
3. Rust `Request::new()` expects URL, source URL, resource type, and method. Android's `WebResourceRequest` does not directly expose Chromium's full resource type or the true initiator for each subresource. The bridge therefore needs a documented best-effort classification strategy; use main-frame state, request headers such as `Accept` / `Sec-Fetch-Dest` when available, request method, and a safely maintained page URL. Do not assume every subresource's initiator equals the top-level page without validating this.
4. WebView's interception callback runs away from the UI thread. Avoid UI operations in the JNI decision path. The engine lifecycle and thread-safety must be designed for concurrent callbacks.
5. The crate's `single-thread` feature is enabled by default and makes the engine non-`Send`/non-`Sync`. Evaluate disabling default features and explicitly enabling required ones (for example `embedded-domain-resolver` and `full-regex-handling`) so the native wrapper can use a thread-safe access model. Confirm against the exact pinned crate version during the native proof-of-concept.
6. Cosmetic filtering is a separate integration stage. The APK already uses AndroidX `DOCUMENT_START_SCRIPT` support conditionally. Use a narrowly scoped, origin-limited content script or a carefully controlled post-load script; do not broaden the current wildcard `YTCarBridge` authority.
7. Resource replacement / redirect rules require explicit response handling; they are not automatically implemented by a boolean block decision.
8. Keep `player-bridge.js` YouTube Skip Ads as fallback until real-device tests establish that the Rust network layer does not regress playback. Brave Rust cannot guarantee removal of every server-side or media-stream-integrated YouTube ad.

## Build constraints / recommended next stage
The GitHub repository default branch contains the APK but no Android Gradle source project. Therefore there is no original Gradle build to modify directly. A low-risk proof of concept can add a small Rust JNI library (NDK targets selected from the APK/device ABI requirements), a minimal Smali/JNI bridge, and the library payload through an Apktool-based patch/rebuild pipeline. Do not attempt a full Java/Kotlin source reconstruction as the first step.

Recommended sequence:
1. Inspect exact device ABI(s) and WebView provider version used for testing.
2. Build and test a tiny JNI wrapper around a pinned `adblock` crate version independently.
3. Validate engine initialization, filter parsing, one request decision, thread behaviour, and fail-open/fallback behaviour.
4. Integrate the wrapper at `MediaButtonHelper.shouldInterceptAd()` and update only the required Smali call signatures.
5. Add cosmetic filtering and resource replacement in separate, testable stages.
6. Preserve existing YouTube JS fallback, media service, phone playback, Android Auto projection service, and existing app settings.
7. Rebuild, align, sign as a separate candidate APK, then test crash-free startup, playback, navigation, Android Auto and representative websites.

## Important scope note
This is a static reverse-engineering audit of the supplied APK. No runtime instrumentation, emulator testing, real-device testing, rebuild, or signing was performed.
