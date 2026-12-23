package com.otonoj1301.ytcar.mod;

import java.util.Map;
import java.util.WeakHashMap;

/**
 * Keeps the current top-level document URL separately for each WebView.
 *
 * Weak keys avoid retaining a WebView after its owner releases it. Every
 * operation is synchronized because shouldInterceptRequest may be invoked
 * from WebView-managed background threads.
 */
final class WebViewFrameContextStore {
    private final Map<Object, String> mainFrameUrls = new WeakHashMap<>();

    synchronized void updateMainFrameUrl(Object webView, String url) {
        if (webView == null) {
            return;
        }

        if (isHttpUrl(url)) {
            mainFrameUrls.put(webView, url);
        } else {
            // A non-HTTP(S) top-level navigation must not inherit an old origin.
            mainFrameUrls.remove(webView);
        }
    }

    synchronized String getMainFrameUrl(Object webView) {
        if (webView == null) {
            return "";
        }
        String value = mainFrameUrls.get(webView);
        return value != null ? value : "";
    }

    synchronized void clear(Object webView) {
        if (webView != null) {
            mainFrameUrls.remove(webView);
        }
    }

    private static boolean isHttpUrl(String value) {
        return value != null
                && (value.regionMatches(true, 0, "http://", 0, 7)
                || value.regionMatches(true, 0, "https://", 0, 8));
    }
}
