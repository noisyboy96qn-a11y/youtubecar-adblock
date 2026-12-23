# YouTubeCar Brave Adblock — Phase 3 performance and lifecycle

## Stage 2 result recorded from device testing

The user confirmed:
- Video loading remains fast.
- Video-ad blocking rate is good.
- A small number of video ads can still get through.
- The existing YouTube Skip Ads JavaScript remains as a secondary safety net for those misses.

The intended architecture remains Brave adblock-rust as the primary network filter, with the existing Skip Ads bridge as a supplementary video-ad fallback.

## Phase 3 implementation

### Request-path overhead
- Read the WebView request headers once per interception and reuse the map.
- Prefer `Sec-Fetch-Dest`, then `Sec-Fetch-Mode`, `Accept`, and finally the URL path extension for resource classification.
- Maintain the current top-level HTTP(S) page URL. When a subresource has no `Referer`, use that top-level URL as the request source instead of incorrectly using the resource URL itself.
- Keep unknown source context empty rather than silently marking an unknown third-party request as first-party.

### JNI and engine concurrency
- Add `nativeCreateBytes(byte[])` so the filter asset crosses JNI as UTF-8 bytes rather than a large Java UTF-16 String.
- Keep `nativeCreate(String)` for compatibility and testing.
- Store immutable `Engine` instances in `Arc<Engine>`.
- Protect only the handle registry with `RwLock`; clone the `Arc` under a short read lock and perform rule matching outside the registry lock.
- Preserve exception-rule evaluation in `Engine::check_network_request`.
- Keep `nativeDestroy` safe for in-flight calls because each request holds its own `Arc`.

### Lifecycle and fallback
- Engine initialization remains off the UI thread.
- Failed initialization can retry after a 30-second backoff.
- Requests made before the engine is ready, or when a per-request native error occurs, return the legacy-fallback decision.
- Existing domain fallback and existing `player-bridge.js` Skip Ads logic remain enabled.
- No filter-list network downloads are performed in the WebView request callback.

### Observability
The Java manager exposes a compact in-process metric snapshot:
- total evaluated requests
- blocked requests
- allowed requests (including exception-rule matches)
- engine/request errors that were passed to fallback

No per-request logging is added to the hot path.

## Validation performed / pending

Host Rust tests cover:
- blocking and exception rules
- same-site versus third-party request context
- unknown source context
- invalid URL handling
- concurrent read-only engine access from 16 threads
- native handle removal semantics

Android validation should additionally cover:
- UTF-8 byte-array engine creation
- legacy String JNI creation compatibility
- concurrent native decisions
- APK install and engine initialization on Android
- real-device video start latency, false positives, missed ads, Skip Ads fallback, phone media and Android Auto.

## Acceptance criteria for Phase 3

1. All Rust formatting, unit tests and Clippy pass.
2. Three Android ABI libraries compile and export `nativeCreateBytes`.
3. Candidate APK keeps the fixed uncompressed/16-KiB-aligned native library packaging.
4. Android instrumentation passes byte-based initialization, exception and concurrent-request checks.
5. Existing Skip Ads and legacy domain fallback remain present.
6. User device testing confirms no measurable regression in video start time and no new blocking of playback/media/navigation.