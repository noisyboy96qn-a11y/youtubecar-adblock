# APK structural analysis

- Package: `com.ltdat.ytcar`
- Version code: ``
- Version name: ``
- minSdkVersion: `unspecified`
- targetSdkVersion: `unspecified`

## Requested permissions
- `android.permission.INTERNET`
- `android.permission.ACCESS_NETWORK_STATE`
- `android.permission.RECORD_AUDIO`
- `android.permission.MODIFY_AUDIO_SETTINGS`
- `android.permission.BLUETOOTH`
- `android.permission.POST_NOTIFICATIONS`
- `android.permission.FOREGROUND_SERVICE`
- `android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK`
- `android.permission.WAKE_LOCK`
- `android.permission.WRITE_EXTERNAL_STORAGE`
- `android.permission.READ_PHONE_STATE`
- `android.permission.READ_EXTERNAL_STORAGE`
- `com.ltdat.ytcar.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION`

## Application
- label: `@string/app_name`
- theme: `@style/Theme.YTCar`
- usesCleartextTraffic: `false`
- allowBackup: `true`
- supportsRtl: `true`

## Activity declarations (6)
- `com.otonoj1301.ytcar.AccountActivity` exported=`false` enabled=`default`
- `com.otonoj1301.ytcar.GestureSettingsActivity` exported=`false` enabled=`default`
- `com.otonoj1301.ytcar.MediaButtonSettingsActivity` exported=`false` enabled=`default`
- `com.otonoj1301.ytcar.MainActivity` exported=`true` enabled=`default`
  - actions: android.intent.action.MAIN; categories: android.intent.category.LAUNCHER
  - actions: android.media.action.MEDIA_PLAY_FROM_SEARCH; categories: android.intent.category.DEFAULT
  - actions: android.intent.action.VIEW; categories: android.intent.category.DEFAULT, android.intent.category.BROWSABLE
- `com.otonoj1301.ytcar.OpenPlayerActivity` exported=`false` enabled=`default`
- `com.google.android.play.core.common.PlayCoreDialogWrapperActivity` exported=`false` enabled=`default`

## Activity-Alias declarations (0)

## Service declarations (2)
- `com.otonoj1301.ytcar.media.PlaybackService` exported=`false` enabled=`default`
  - actions: android.intent.action.MEDIA_BUTTON; categories: 
- `com.otonoj1301.ytcar.car.YTCarService` exported=`true` enabled=`default`
  - actions: android.intent.action.MAIN; categories: com.google.android.gms.car.category.CATEGORY_PROJECTION, com.google.android.gms.car.category.CATEGORY_PROJECTION_OEM

## Receiver declarations (2)
- `androidx.media.session.MediaButtonReceiver` exported=`true` enabled=`default`
  - actions: android.intent.action.MEDIA_BUTTON; categories: 
- `androidx.profileinstaller.ProfileInstallReceiver` exported=`true` enabled=`true`
  - actions: androidx.profileinstaller.action.INSTALL_PROFILE; categories: 
  - actions: androidx.profileinstaller.action.SKIP_FILE; categories: 
  - actions: androidx.profileinstaller.action.SAVE_PROFILE; categories: 
  - actions: androidx.profileinstaller.action.BENCHMARK_OPERATION; categories: 

## Provider declarations (2)
- `com.otonoj1301.ytcar.media.ArtworkProvider` exported=`true` enabled=`default`
- `androidx.startup.InitializationProvider` exported=`false` enabled=`default`

## APK payload
- DEX files (0): 
- Native libraries (0): none

## Decoded directory counts
- decoded/smali: 6307 files
- decoded/smali_classes2: 9 files
- decoded/smali_classes3: 2 files
- decoded/res: 791 files
- decoded/assets: 5 files
