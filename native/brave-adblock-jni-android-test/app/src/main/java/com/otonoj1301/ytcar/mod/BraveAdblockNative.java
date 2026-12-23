package com.otonoj1301.ytcar.mod;

import java.nio.charset.StandardCharsets;

/** JNI declarations shared by the Android smoke-test harness. */
public final class BraveAdblockNative {
    static {
        System.loadLibrary("brave_adblock_jni");
    }

    private BraveAdblockNative() {}

    public static native long nativeCreate(String rules);
    public static native long nativeCreateBytes(byte[] rulesUtf8);

    public static native int nativeShouldBlock(
            long handle,
            String url,
            String sourceUrl,
            String requestType,
            String method);

    public static native void nativeDestroy(long handle);

    public static long createUtf8(String rules) {
        return nativeCreateBytes(rules.getBytes(StandardCharsets.UTF_8));
    }
}
