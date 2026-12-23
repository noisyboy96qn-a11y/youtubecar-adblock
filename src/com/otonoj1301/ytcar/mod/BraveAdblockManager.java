package com.otonoj1301.ytcar.mod;

import android.content.Context;
import android.net.Uri;
import android.os.Process;
import android.os.SystemClock;
import android.util.Log;
import android.webkit.WebResourceRequest;
import android.webkit.WebView;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;
import java.util.concurrent.atomic.AtomicReference;

/**
 * Phase 2 application adapter for Brave adblock-rust.
 *
 * Decision contract:
 *   1 = Brave matched a blocking rule
 *   0 = Brave evaluated and allowed the request (including exception rules)
 *  -1 = engine/request error; caller may use the old domain blocker.
 *
 * Main-frame URL is retained as context for requests without a Referer header.
 * Filter data is read as UTF-8 bytes and parsed on a background thread.
 */
public final class BraveAdblockManager {
    private static final String TAG = "YTCarBraveAdblock";
    private static final String FILTER_ASSET = "brave-adblock-filters.txt";
    private static final long RETRY_DELAY_MS = 30_000L;
    private static final int INITIAL_FILTER_BUFFER = 4 * 1024 * 1024;

    // 0=cold, 1=initializing, 2=ready, -1=failed (retry after backoff).
    private static final AtomicInteger STATE = new AtomicInteger(0);
    private static final AtomicLong RETRY_AFTER_MS = new AtomicLong(0L);
    private static volatile long engineHandle = 0L;
    private static final AtomicReference<String> MAIN_FRAME_URL =
            new AtomicReference<>("");

    private static final AtomicLong REQUESTS = new AtomicLong();
    private static final AtomicLong BLOCKED = new AtomicLong();
    private static final AtomicLong ALLOWED = new AtomicLong();
    private static final AtomicLong ERRORS = new AtomicLong();

    private BraveAdblockManager() {}

    /** Start one background initialization attempt. Failure can be retried after backoff. */
    public static void initializeAsync(Context suppliedContext) {
        if (suppliedContext == null) {
            return;
        }

        int current = STATE.get();
        if (current == 1 || current == 2) {
            return;
        }
        if (current == -1 && SystemClock.elapsedRealtime() < RETRY_AFTER_MS.get()) {
            return;
        }
        if (!STATE.compareAndSet(current, 1)) {
            return;
        }

        Context appContext = suppliedContext.getApplicationContext();
        final Context context = appContext != null ? appContext : suppliedContext;
        Thread initializer = new Thread(new InitTask(context), "YTCar-BraveAdblock-Init");
        initializer.setDaemon(true);
        initializer.start();
    }

    /**
     * Called from WebViewClient.shouldInterceptRequest on a WebView background thread.
     * This method performs no file I/O, network I/O, or UI operations.
     */
    public static int shouldBlock(WebView webView, WebResourceRequest request) {
        if (request == null) {
            ERRORS.incrementAndGet();
            return -1;
        }

        long handle = engineHandle;
        if (handle == 0L || STATE.get() != 2) {
            if (webView != null) {
                initializeAsync(webView.getContext());
            }
            ERRORS.incrementAndGet();
            return -1;
        }

        try {
            Uri requestUri = request.getUrl();
            if (requestUri == null) {
                ERRORS.incrementAndGet();
                return -1;
            }

            String url = requestUri.toString();
            Map<String, String> headers = request.getRequestHeaders();
            boolean mainFrame = request.isForMainFrame();

            String referer = getHeader(headers, "referer");
            String sourceUrl;

            if (mainFrame) {
                // Update context before subresources start. For a top-level
                // navigation with no Referer, the document is first-party to itself.
                sourceUrl = hasText(referer) ? referer : url;
                MAIN_FRAME_URL.set(isWebUrl(url) ? url : "");
            } else {
                sourceUrl = hasText(referer) ? referer : MAIN_FRAME_URL.get();
            }

            if (sourceUrl == null) {
                sourceUrl = "";
            }

            String type = classifyRequest(requestUri, headers, mainFrame);
            String method = request.getMethod();
            if (!hasText(method)) {
                method = "GET";
            }

            int decision = BraveAdblockNative.nativeShouldBlock(
                    handle, url, sourceUrl, type, method);

            REQUESTS.incrementAndGet();
            if (decision == 1) {
                BLOCKED.incrementAndGet();
            } else if (decision == 0) {
                ALLOWED.incrementAndGet();
            } else {
                ERRORS.incrementAndGet();
            }
            return decision;
        } catch (Throwable error) {
            ERRORS.incrementAndGet();
            Log.w(TAG, "Brave request evaluation failed; using fallback for this request", error);
            return -1;
        }
    }

    private static boolean hasText(String value) {
        return value != null && value.length() != 0;
    }

    private static boolean isWebUrl(String value) {
        return value != null && (value.regionMatches(true, 0, "http://", 0, 7)
                || value.regionMatches(true, 0, "https://", 0, 8));
    }

    private static String getHeader(Map<String, String> headers, String requestedName) {
        if (headers == null || requestedName == null) {
            return null;
        }
        // WebView commonly returns canonical/lowercase header names. Try direct
        // lookup first; scan only when the map implementation is case-sensitive.
        String value = headers.get(requestedName);
        if (value != null) {
            return value;
        }
        for (Map.Entry<String, String> entry : headers.entrySet()) {
            String key = entry.getKey();
            if (key != null && key.equalsIgnoreCase(requestedName)) {
                return entry.getValue();
            }
        }
        return null;
    }

    private static String classifyRequest(
            Uri uri,
            Map<String, String> headers,
            boolean mainFrame) {
        if (mainFrame) {
            return "document";
        }

        String destination = getHeader(headers, "sec-fetch-dest");
        if (hasText(destination)) {
            switch (destination.toLowerCase(Locale.ROOT)) {
                case "document": return "document";
                case "iframe":
                case "frame": return "subdocument";
                case "script":
                case "worker":
                case "sharedworker": return "script";
                case "style": return "stylesheet";
                case "image":
                case "imageset": return "image";
                case "font": return "font";
                case "audio":
                case "video":
                case "track": return "media";
                case "object":
                case "embed": return "object";
                case "empty": return "xmlhttprequest";
                default: break;
            }
        }

        String mode = getHeader(headers, "sec-fetch-mode");
        if (mode != null && "navigate".equalsIgnoreCase(mode)) {
            return "subdocument";
        }

        String accept = getHeader(headers, "accept");
        if (hasText(accept)) {
            String value = accept.toLowerCase(Locale.ROOT);
            if (value.contains("text/css")) return "stylesheet";
            if (value.contains("image/")) return "image";
            if (value.contains("font/") || value.contains("application/font")) return "font";
            if (value.contains("audio/") || value.contains("video/")) return "media";
            if (value.contains("javascript") || value.contains("ecmascript")) return "script";
            if (value.contains("text/html")) return "subdocument";
            if (value.contains("application/json") || value.contains("text/xml")
                    || value.contains("application/xml")) return "xmlhttprequest";
        }

        String path = uri.getPath();
        if (path == null) {
            return "other";
        }
        String lowerPath = path.toLowerCase(Locale.ROOT);
        if (endsWithAny(lowerPath, ".js", ".mjs", ".cjs")) return "script";
        if (endsWithAny(lowerPath, ".css")) return "stylesheet";
        if (endsWithAny(lowerPath, ".png", ".jpg", ".jpeg", ".gif", ".webp",
                ".svg", ".ico", ".avif", ".bmp")) return "image";
        if (endsWithAny(lowerPath, ".woff", ".woff2", ".ttf", ".otf")) return "font";
        if (endsWithAny(lowerPath, ".mp4", ".webm", ".mp3", ".m4a",
                ".aac", ".ogg", ".m3u8", ".mpd")) return "media";
        if (endsWithAny(lowerPath, ".html", ".htm")) return "subdocument";
        return "other";
    }

    private static boolean endsWithAny(String value, String... suffixes) {
        for (String suffix : suffixes) {
            if (value.endsWith(suffix)) {
                return true;
            }
        }
        return false;
    }

    private static byte[] readFilterAsset(Context context) throws Exception {
        try (InputStream input = context.getAssets().open(FILTER_ASSET);
             ByteArrayOutputStream output =
                     new ByteArrayOutputStream(INITIAL_FILTER_BUFFER)) {
            byte[] buffer = new byte[32 * 1024];
            int count;
            while ((count = input.read(buffer)) != -1) {
                output.write(buffer, 0, count);
            }
            byte[] data = output.toByteArray();
            if (data.length < 1000) {
                throw new IllegalStateException(
                        "Filter asset is unexpectedly small: " + data.length);
            }
            return data;
        }
    }

    /** Returns a compact diagnostic snapshot without logging every request. */
    public static String getMetricsSnapshot() {
        return "state=" + STATE.get()
                + ",requests=" + REQUESTS.get()
                + ",blocked=" + BLOCKED.get()
                + ",allowed=" + ALLOWED.get()
                + ",errors=" + ERRORS.get();
    }

    private static final class InitTask implements Runnable {
        private final Context context;

        InitTask(Context context) {
            this.context = context;
        }

        @Override
        public void run() {
            long startedAt = SystemClock.elapsedRealtime();
            try {
                Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND);
                System.loadLibrary("brave_adblock_jni");
                byte[] rules = readFilterAsset(context);
                long handle = BraveAdblockNative.nativeCreateBytes(rules);
                if (handle == 0L) {
                    throw new IllegalStateException("Native engine returned an invalid handle");
                }

                engineHandle = handle;
                RETRY_AFTER_MS.set(0L);
                STATE.set(2);

                long elapsed = SystemClock.elapsedRealtime() - startedAt;
                Log.i(TAG, "Brave adblock-rust engine ready; loaded " + rules.length
                        + " UTF-8 bytes in " + elapsed + " ms");
            } catch (Throwable error) {
                RETRY_AFTER_MS.set(SystemClock.elapsedRealtime() + RETRY_DELAY_MS);
                STATE.set(-1);
                Log.e(TAG, "Brave engine initialization failed; retaining legacy blocker", error);
            }
        }
    }
}
