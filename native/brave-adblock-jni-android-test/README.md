# Android JNI smoke-test harness

Minimal Android test application used only to load the POC shared library on an Android Emulator.

- App minSdk: 28
- Compile/target SDK: 35
- Java package for JNI declarations intentionally matches the planned production JNI class:
  com.otonoj1301.ytcar.mod.BraveAdblockNative
- Instrumentation test verifies native library loading, native engine creation, network blocking, exception handling, release semantics, and concurrent request checks.

The test harness does not include or modify the YouTubeCar APK.
