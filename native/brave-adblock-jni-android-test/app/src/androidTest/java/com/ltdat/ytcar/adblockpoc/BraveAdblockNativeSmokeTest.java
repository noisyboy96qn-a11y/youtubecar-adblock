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
    public void byteBasedInitializationAppliesBlockAndExceptionRules() {
        long handle = BraveAdblockNative.createUtf8(FILTERS);
        assertNotEquals("nativeCreateBytes must return a valid engine handle", 0L, handle);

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
    public void engineAllowsConcurrentCallsWithoutApplicationWideSerialization() throws Exception {
        long handle = BraveAdblockNative.createUtf8(FILTERS);
        assertNotEquals(0L, handle);

        ExecutorService pool = Executors.newFixedThreadPool(8);
        try {
            List<Callable<Integer>> calls = new ArrayList<>();
            for (int i = 0; i < 64; i++) {
                final boolean expectedBlock = (i % 2) == 0;
                calls.add(() -> BraveAdblockNative.nativeShouldBlock(
                        handle,
                        expectedBlock
                                ? "https://ads.example/banner.js"
                                : "https://cdn.example/content.js",
                        "https://publisher.example/",
                        "script",
                        "GET"));
            }
            List<Future<Integer>> results = pool.invokeAll(calls);
            for (int i = 0; i < results.size(); i++) {
                assertEquals((i % 2) == 0 ? 1 : 0, (int) results.get(i).get());
            }
        } finally {
            pool.shutdownNow();
            BraveAdblockNative.nativeDestroy(handle);
        }
    }

    @Test
    public void stringBasedCreationRemainsBackwardCompatible() {
        long handle = BraveAdblockNative.nativeCreate(FILTERS);
        assertNotEquals(0L, handle);
        try {
            assertEquals(1, BraveAdblockNative.nativeShouldBlock(
                    handle,
                    "https://ads.example/banner.js",
                    "https://publisher.example/",
                    "script",
                    "GET"));
        } finally {
            BraveAdblockNative.nativeDestroy(handle);
        }
    }
}
