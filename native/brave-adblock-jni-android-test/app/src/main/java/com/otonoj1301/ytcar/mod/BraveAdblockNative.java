package com.otonoj1301.ytcar.mod;

/** JNI surface matching the exported functions in libbrave_adblock_jni.so. */
public final class BraveAdblockNative {
    static {
        System.loadLibrary("brave_adblock_jni");
    }

    private BraveAdblockNative() {}

    public static native long nativeCreate(String rules);

    /** Returns 1=block, 0=allow, -1=engine/request error. */
    public static native int nativeShouldBlock(
            long handle,
            String url,
            String sourceUrl,
            String requestType,
            String method);

    public static native void nativeDestroy(long handle);
}
