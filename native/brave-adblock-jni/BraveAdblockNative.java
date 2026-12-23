package com.otonoj1301.ytcar.mod;

/**
 * JNI surface for the Brave adblock-rust proof of concept.
 * This Java class is not injected into the baseline APK by the POC build.
 */
public final class BraveAdblockNative {
    static {
        System.loadLibrary("brave_adblock_jni");
    }

    private BraveAdblockNative() {}

    /** Builds an immutable engine from newline-separated ABP/uBO-compatible rules. */
    public static native long nativeCreate(String rules);

    /**
     * Returns 1=block, 0=allow, -1=engine/request error.
     * The caller should preserve the legacy blocker as a fallback for -1.
     */
    public static native int nativeShouldBlock(
            long handle,
            String url,
            String sourceUrl,
            String requestType,
            String method);

    /** Releases the handle; any in-flight checks finish safely. */
    public static native void nativeDestroy(long handle);
}
