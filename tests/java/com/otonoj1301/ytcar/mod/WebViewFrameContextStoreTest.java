package com.otonoj1301.ytcar.mod;

import java.util.concurrent.CountDownLatch;
import java.util.concurrent.atomic.AtomicReference;

/** Standalone JVM regression tests; no Android runtime or test framework required. */
public final class WebViewFrameContextStoreTest {
    public static void main(String[] args) throws Exception {
        keepsContextsIsolatedByWebView();
        replacesAndClearsAContext();
        rejectsNonHttpMainFrameUrls();
        handlesConcurrentWebViewCallbacks();
        System.out.println("WebViewFrameContextStore tests passed.");
    }

    private static void keepsContextsIsolatedByWebView() {
        WebViewFrameContextStore store = new WebViewFrameContextStore();
        Object first = new Object();
        Object second = new Object();

        store.updateMainFrameUrl(first, "https://one.example/watch");
        store.updateMainFrameUrl(second, "https://two.example/home");

        assertEquals("https://one.example/watch", store.getMainFrameUrl(first));
        assertEquals("https://two.example/home", store.getMainFrameUrl(second));
        assertEquals("", store.getMainFrameUrl(new Object()));
    }

    private static void replacesAndClearsAContext() {
        WebViewFrameContextStore store = new WebViewFrameContextStore();
        Object webView = new Object();

        store.updateMainFrameUrl(webView, "https://first.example/");
        store.updateMainFrameUrl(webView, "https://second.example/video");
        assertEquals("https://second.example/video", store.getMainFrameUrl(webView));

        store.clear(webView);
        assertEquals("", store.getMainFrameUrl(webView));
    }

    private static void rejectsNonHttpMainFrameUrls() {
        WebViewFrameContextStore store = new WebViewFrameContextStore();
        Object webView = new Object();

        store.updateMainFrameUrl(webView, "https://valid.example/");
        store.updateMainFrameUrl(webView, "file:///android_asset/index.html");
        assertEquals("", store.getMainFrameUrl(webView));

        store.updateMainFrameUrl(webView, "data:text/html,hello");
        assertEquals("", store.getMainFrameUrl(webView));
    }

    private static void handlesConcurrentWebViewCallbacks() throws Exception {
        final int workers = 24;
        final int iterations = 1000;
        final WebViewFrameContextStore store = new WebViewFrameContextStore();
        final Object[] webViews = new Object[workers];
        final String[] expectedUrls = new String[workers];
        final CountDownLatch ready = new CountDownLatch(workers);
        final CountDownLatch start = new CountDownLatch(1);
        final CountDownLatch done = new CountDownLatch(workers);
        final AtomicReference<Throwable> failure = new AtomicReference<>();

        for (int i = 0; i < workers; i++) {
            final int index = i;
            webViews[i] = new Object();
            expectedUrls[i] = "https://webview-" + i + ".example/watch";
            Thread thread = new Thread(() -> {
                ready.countDown();
                try {
                    start.await();
                    for (int n = 0; n < iterations; n++) {
                        store.updateMainFrameUrl(webViews[index], expectedUrls[index]);
                        String actual = store.getMainFrameUrl(webViews[index]);
                        if (!expectedUrls[index].equals(actual)) {
                            throw new AssertionError("Context crossed between WebViews: " + actual);
                        }
                    }
                } catch (Throwable error) {
                    failure.compareAndSet(null, error);
                } finally {
                    done.countDown();
                }
            }, "frame-context-test-" + i);
            thread.start();
        }

        ready.await();
        start.countDown();
        done.await();

        if (failure.get() != null) {
            throw new AssertionError("Concurrent context test failed", failure.get());
        }
        for (int i = 0; i < workers; i++) {
            assertEquals(expectedUrls[i], store.getMainFrameUrl(webViews[i]));
        }
    }

    private static void assertEquals(String expected, String actual) {
        if (expected == null ? actual != null : !expected.equals(actual)) {
            throw new AssertionError("Expected <" + expected + "> but was <" + actual + ">");
        }
    }
}
