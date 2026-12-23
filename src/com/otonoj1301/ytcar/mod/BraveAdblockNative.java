package com.otonoj1301.ytcar.mod;

/** JNI declarations matching the exported symbols in libbrave_adblock_jni.so. */
public final class BraveAdblockNative {
    private BraveAdblockNative() {}

    /** Compatibility entry point used by the native smoke-test harness. */
    public static native long nativeCreate(String rules);

    /** Lower-copy UTF-8 asset entry point used by YouTubeCar in production. */
    public static native long nativeCreateBytes(byte[] rulesUtf8);

    /** Returns 1=block, 0=allow, -1=engine unavailable or request error. */
    public static native int nativeShouldBlock(
            long handle,
            String url,
            String sourceUrl,
            String requestType,
            String method);

    public static native void nativeDestroy(long handle);
}
