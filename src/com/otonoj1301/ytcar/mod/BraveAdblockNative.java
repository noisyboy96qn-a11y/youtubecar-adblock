package com.otonoj1301.ytcar.mod;

/** JNI declarations matching the exported symbols in libbrave_adblock_jni.so. */
public final class BraveAdblockNative {
    private BraveAdblockNative() {}

    /** Retained for compatibility with the Phase 1 bridge. */
    public static native long nativeCreate(String rules);

    /** Phase 2 fast path: pass the filter asset as UTF-8 bytes without a Java String copy. */
    public static native long nativeCreateBytes(byte[] rules);

    /** Returns 1=block, 0=allow, -1=engine unavailable or request error. */
    public static native int nativeShouldBlock(
            long handle,
            String url,
            String sourceUrl,
            String requestType,
            String method);

    public static native void nativeDestroy(long handle);
}
