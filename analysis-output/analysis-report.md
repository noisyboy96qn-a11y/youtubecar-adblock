# APK structural analysis (corrected)

- APK: `YoutubeCar-v17-Personal-PhoneMedia-Unlocked.apk`
- File size: 12,994,398 bytes
- SHA-256: `3f2f1e8347b24ea9eb28b0c5897a492f35362221e9ebe10803776653a3a93e88`
- Package: `com.ltdat.ytcar`
- Version code: `1`
- Version name: `0.1.1`
- minSdkVersion: `28` (Android 9)
- targetSdkVersion: `36`
- compileSdkVersion: `37`

## DEX and native payload
- DEX files: 3 (`classes.dex`, `classes2.dex`, `classes3.dex`), confirmed by the three decoded Smali roots.
- Decoded Smali files: 6,318 (`smali`: 6,307; `smali_classes2`: 9; `smali_classes3`: 2).
- Bundled native libraries: none found.
- Decoded resource files: 791.
- Assets: 5 files, including `player-bridge.js` and `facebook-layout.js`.

## Main components
- Activities: `MainActivity`, `AccountActivity`, `GestureSettingsActivity`, `MediaButtonSettingsActivity`, `OpenPlayerActivity` and Play Core dialog wrapper.
- Services: `PlaybackService` (foreground media playback) and `YTCarService` (Android Auto projection).
- WebView: `PlaybackWebView` extends Android WebView; `BrowserClient` extends WebViewClient; `ChromeClient` extends WebChromeClient.
- Android Auto service declares both `CATEGORY_PROJECTION` and `CATEGORY_PROJECTION_OEM`.

## Requested permissions
- `INTERNET`
- `ACCESS_NETWORK_STATE`
- `RECORD_AUDIO`
- `MODIFY_AUDIO_SETTINGS`
- `BLUETOOTH` (maxSdk 30)
- `POST_NOTIFICATIONS`
- `FOREGROUND_SERVICE`
- `FOREGROUND_SERVICE_MEDIA_PLAYBACK`
- `WAKE_LOCK`
- Legacy external-storage permissions with max SDK limits where applicable
- `READ_PHONE_STATE`

See `AndroidManifest.xml`, `apktool.yml` and `smali-webview-media-hooks.txt` alongside the complete decompiled tree.
