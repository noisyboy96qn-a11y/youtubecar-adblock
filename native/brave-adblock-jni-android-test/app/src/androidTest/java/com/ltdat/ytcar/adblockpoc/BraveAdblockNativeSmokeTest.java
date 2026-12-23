package com.ltdat.ytcar.adblockpoc;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNotEquals;

import com.otonoj1301.ytcar.mod.BraveAdblockNative;
import androidx.test.ext.junit.runners.AndroidJUnit4;

import org.junit.Test;
import org.junit.runner.RunWith;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

@RunWith(AndroidJUnit4.class)
public class BraveAdblockNativeSmokeTest {
    private static final String FILTERS =
            "||ads.example^\n" +
            "@@||ads.example/allowed^\n";

    @Test
    public void loadsNativeLibraryAndAppliesBlockAndExceptionRules() {
        long handle = BraveAdblockNative.nativeCreate(FILTERS);
        assertNotEquals("nativeCreate must return a valid engine handle", 0L, handle);

        try {
            assertEquals(1, BraveAdblockNative.nativeShouldBlock(
                    handle,
                    "https://ads.example/banner.js",
                    "https://publisher.example/",
                    "script",
                    "GET"));

            assertEquals(0, BraveAdblockNative.nativeShouldBlock(
                    handle,
                    "https://cdn.example/content.js",
                    "https://publisher.example/",
                    "script",
                    "GET"));

            assertEquals(0, BraveAdblockNative.nativeShouldBlock(
                    handle,
                    "https://ads.example/allowed/player.js",
                    "https://publisher.example/",
                    "script",
                    "GET"));
        } finally {
            BraveAdblockNative.nativeDestroy(handle);
        }

        assertEquals(-1, BraveAdblockNative.nativeShouldBlock(
                handle,
                "https://ads.example/banner.js",
                "https://publisher.example/",
                "script",
                "GET"));
    }

    @Test
    public void serializesConcurrentRequestChecks() throws Exception {
        long handle = BraveAdblockNative.nativeCreate(FILTERS);
        assertNotEquals(0L, handle);

        ExecutorService pool = Executors.newFixedThreadPool(4);
        try {
            List<Callable<Integer>> calls = new ArrayList<>();
            for (int i = 0; i < 12; i++) {
                calls.add(() -> BraveAdblockNative.nativeShouldBlock(
                        handle,
                        "https://ads.example/banner.js",
                        "https://publisher.example/",
                        "script",
                        "GET"));
            }
            List<Future<Integer>> results = pool.invokeAll(calls);
            for (Future<Integer> result : results) {
                assertEquals(1, (int) result.get());
            }
        } finally {
            pool.shutdownNow();
            BraveAdblockNative.nativeDestroy(handle);
        }
    }
}
