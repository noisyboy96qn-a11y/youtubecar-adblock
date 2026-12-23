# Brave Adblock Rust JNI proof of concept

This directory builds a small Android native library around Brave's adblock-rust engine. It is deliberately isolated from the application APK: no Smali files are patched and no candidate APK is built in this stage.

## Scope

- Pin the engine to adblock = 0.14.0.
- Build a JNI cdylib for Android ABIs arm64-v8a, armeabi-v7a, and x86_64.
- Parse newline-separated ABP/uBO-style rules into an immutable engine.
- Check WebView network requests with URL, source URL, resource type, and HTTP method.
- Serialize engine access with a mutex.
- Use a handle registry with Arc so a destroy operation cannot free an engine while an in-flight check is using it.
- Return a tri-state decision: 1=block, 0=allow, -1=error. The APK caller must use the existing static-domain blocker as fallback on -1.

## Feature selection

The crate uses default-features = false and explicitly enables embedded-domain-resolver and full-regex-handling. The default single-thread feature is intentionally omitted: the JNI layer must be safe to call from WebView's background request callbacks. A global engine mutex serializes access and the host tests compile-check the Send/Sync path. The exact dependency graph is resolved and exercised in CI.

## JNI API

Java surface: com.otonoj1301.ytcar.mod.BraveAdblockNative

- nativeCreate(String rules): long
- nativeShouldBlock(long handle, String url, String sourceUrl, String requestType, String method): int
- nativeDestroy(long handle): void

The matching Java declaration is in BraveAdblockNative.java for the later Smali integration step. This POC does not add that class to the APK.

## Important integration notes

1. Android WebView exposes limited request metadata compared with Chromium's internal request model. The future Smali/Java adapter must map each request to an adblock request type conservatively. Prefer isForMainFrame, request headers such as Accept and Sec-Fetch-Dest where present, and a carefully maintained top-level document URL. Never classify every subresource as a script.
2. JNI is called from a non-UI WebView callback. Do not perform UI operations or synchronous network downloads in the JNI call.
3. Load and compile lists off the UI thread. Engine replacement should be atomic at the Java layer: construct a new handle, switch requests to it, then destroy the previous handle.
4. nativeShouldBlock is intentionally only a boolean network decision at this stage. Redirect resources, URL rewriting, CSP modifications, cosmetic filtering, and scriptlet resources require separate response and content-script work.
5. The existing MediaButtonHelper.shouldInterceptAd() domain matcher and player-bridge.js YouTube skip logic remain untouched until the native build and runtime test pass.

## Build and verification

The GitHub Actions workflow .github/workflows/brave-adblock-jni-poc.yml runs cargo test on the Ubuntu host, builds release shared libraries for the three Android targets, and uploads the libraries, generated Cargo.lock, and Java JNI declaration as an artifact.

A successful cross-compilation is not a runtime test on a physical Android device or Android Emulator.
