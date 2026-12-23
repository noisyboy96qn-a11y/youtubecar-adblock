package com.otonoj1301.ytcar.mod;

import android.content.Context;
import android.util.Log;
import android.webkit.WebResourceRequest;
import android.webkit.WebView;

import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Application-side adapter for Brave adblock-rust.
 *
 * shouldBlock contract:
 *   1 = block
 *   0 = engine evaluated and allowed
 *  -1 = engine unavailable / error; caller may use the old domain matcher.
 *
 * Filter parsing and native initialization are asynchronous. No disk I/O,
 * network access, or WebView UI work is performed in request interception.
 */
public final class BraveAdblockManager {
    private static final String TAG = "YTCarBraveAdblock";
    private static final String FILTER_ASSET = "brave-adblock-filters.txt";

    // 0=not started, 1=initializing, 2=ready, -1=unavailable.
    private static final AtomicInteger STATE = new AtomicInteger(0);
    private static volatile long engineHandle = 0L;

    private BraveAdblockManager() {}

    /** Start one background initialization attempt. Safe to call repeatedly. */
    public static void initializeAsync(Context suppliedContext) {
        if (suppliedContext == null || !STATE.compareAndSet(0, 1)) {
            return;
        }

        Context appContext = suppliedContext.getApplicationContext();
        final Context context = appContext != null ? appContext : suppliedContext;
        Thread initializer = new Thread(new InitTask(context), "YTCar-BraveAdblock-Init");
        initializer.setDaemon(true);
        initializer.start();
    }

    /** Called from WebViewClient.shouldInterceptRequest on a non-UI thread. */
    public static int shouldBlock(WebView webView, WebResourceRequest request) {
        if (request == null) {
            return -1;
        }

        long handle = engineHandle;
        if (handle == 0L) {
            // Lazy fallback for projection paths that did not create MainActivity.
            if (STATE.get() == 0 && webView != null) {
                initializeAsync(webView.getContext());
            }
            return -1;
        }

        try {
            if (request.getUrl() == null) {
                return -1;
            }

            String url = request.getUrl().toString();
            String sourceUrl = getHeader(request.getRequestHeaders(), "referer");
            if (sourceUrl == null || sourceUrl.length() == 0) {
                // Conservative first-party assumption if WebView omitted Referer.
                // This avoids treating unknown context as third-party by default.
                sourceUrl = url;
            }

            String requestType = classifyRequest(request);
            String method = request.getMethod();
            if (method == null || method.length() == 0) {
                method = "GET";
            }

            return BraveAdblockNative.nativeShouldBlock(
                    handle, url, sourceUrl, requestType, method);
        } catch (Throwable error) {
            Log.w(TAG, "Request evaluation failed; using legacy fallback", error);
            return -1;
        }
    }

    private static String classifyRequest(WebResourceRequest request) {
        if (request.isForMainFrame()) {
            return "document";
        }

        Map<String, String> headers = request.getRequestHeaders();
        String destination = getHeader(headers, "sec-fetch-dest");
        if (destination != null && destination.length() > 0) {
            String dest = destination.toLowerCase(Locale.ROOT);
            switch (dest) {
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
                case "video": return "media";
                case "object":
                case "embed": return "object";
                case "empty": return "xmlhttprequest";
                default: return "other";
            }
        }

        String accept = getHeader(headers, "accept");
        if (accept != null) {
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
        String url = request.getUrl() != null ? request.getUrl().getPath() : null;
        if (url != null) {
            String path = url.toLowerCase(Locale.ROOT);
            if (path.endsWith(".js") || path.endsWith(".mjs")) return "script";
            if (path.endsWith(".css")) return "stylesheet";
            if (path.endsWith(".png") || path.endsWith(".jpg") || path.endsWith(".jpeg")
                    || path.endsWith(".gif") || path.endsWith(".webp") || path.endsWith(".svg")
                    || path.endsWith(".ico") || path.endsWith(".avif")) return "image";
            if (path.endsWith(".woff") || path.endsWith(".woff2") || path.endsWith(".ttf")
                    || path.endsWith(".otf")) return "font";
            if (path.endsWith(".mp4") || path.endsWith(".webm") || path.endsWith(".mp3")
                    || path.endsWith(".m4a") || path.endsWith(".aac") || path.endsWith(".ogg")) return "media";
            if (path.endsWith(".html") || path.endsWith(".htm")) return "subdocument";
        }
        return "other";
    }

    private static String getHeader(Map<String, String> headers, String requestedName) {
        if (headers == null || requestedName == null) {
            return null;
        }
        for (Map.Entry<String, String> entry : headers.entrySet()) {
            String key = entry.getKey();
            if (key != null && key.equalsIgnoreCase(requestedName)) {
                return entry.getValue();
            }
        }
        return null;
    }

    private static String readFilterAsset(Context context) throws Exception {
        StringBuilder result = new StringBuilder(2 * 1024 * 1024);
        try (InputStream input = context.getAssets().open(FILTER_ASSET);
             InputStreamReader streamReader = new InputStreamReader(input, StandardCharsets.UTF_8);
             BufferedReader reader = new BufferedReader(streamReader, 32 * 1024)) {
            char[] buffer = new char[16 * 1024];
            int count;
            while ((count = reader.read(buffer)) != -1) {
                result.append(buffer, 0, count);
            }
        }
        if (result.length() < 1000) {
            throw new IllegalStateException("Filter asset is unexpectedly small: " + result.length());
        }
        return result.toString();
    }

    private static final class InitTask implements Runnable {
        private final Context context;

        InitTask(Context context) {
            this.context = context;
        }

        @Override
        public void run() {
            try {
                long startedAt = android.os.SystemClock.elapsedRealtime();
                android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_BACKGROUND);
                System.loadLibrary("brave_adblock_jni");
                String rules = readFilterAsset(context);
                long handle = BraveAdblockNative.nativeCreate(rules);
                if (handle == 0L) {
                    throw new IllegalStateException("Native engine returned an invalid handle");
                }
                engineHandle = handle;
                STATE.set(2);
                long elapsed = android.os.SystemClock.elapsedRealtime() - startedAt;
                Log.i(TAG, "Brave adblock-rust engine ready; loaded " + rules.length()
                        + " characters of filter data in " + elapsed + " ms");
            } catch (Throwable error) {
                STATE.set(-1);
                Log.e(TAG, "Brave engine initialization failed; retaining legacy blocker", error);
            }
        }
    }
}
