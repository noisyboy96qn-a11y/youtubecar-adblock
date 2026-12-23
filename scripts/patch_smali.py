#!/usr/bin/env python3
from pathlib import Path
import re
import sys

if len(sys.argv) != 2:
    raise SystemExit("usage: patch_smali.py <apktool-decoded-dir>")
root = Path(sys.argv[1])

browser = root / "smali/com/otonoj1301/ytcar/ui/PlayerScreen$BrowserClient.smali"
main = root / "smali/com/otonoj1301/ytcar/MainActivity.smali"
if not browser.is_file() or not main.is_file():
    raise SystemExit("Expected baseline Smali files were not found")

browser_text = browser.read_text(encoding="utf-8")
method_pattern = re.compile(
    r"\.method public shouldInterceptRequest\(Landroid/webkit/WebView;"
    r"Landroid/webkit/WebResourceRequest;\)Landroid/webkit/WebResourceResponse;\n"
    r".*?^\.end method",
    re.MULTILINE | re.DOTALL,
)
new_method = """ .method public shouldInterceptRequest(Landroid/webkit/WebView;Landroid/webkit/WebResourceRequest;)Landroid/webkit/WebResourceResponse;
    .locals 4

    invoke-static {p1, p2}, Lcom/otonoj1301/ytcar/mod/BraveAdblockManager;->shouldBlock(Landroid/webkit/WebView;Landroid/webkit/WebResourceRequest;)I
    move-result v0

    const/4 v1, 0x1
    if-ne v0, v1, :cond_brave_not_blocked

    new-instance v0, Landroid/webkit/WebResourceResponse;
    new-instance v1, Ljava/io/ByteArrayInputStream;
    const/4 v2, 0x0
    new-array v2, v2, [B
    invoke-direct {v1, v2}, Ljava/io/ByteArrayInputStream;-><init>([B)V
    const-string v2, "text/plain"
    const-string v3, "utf-8"
    invoke-direct {v0, v2, v3, v1}, Landroid/webkit/WebResourceResponse;-><init>(Ljava/lang/String;Ljava/lang/String;Ljava/io/InputStream;)V
    return-object v0

    :cond_brave_not_blocked
    # 0=allow, -1=engine unavailable/error (then legacy fallback).
    if-nez v0, :cond_brave_fallback
    const/4 v0, 0x0
    return-object v0

    :cond_brave_fallback
    invoke-static {p2}, Lcom/otonoj1301/ytcar/mod/MediaButtonHelper;->shouldInterceptAd(Landroid/webkit/WebResourceRequest;)Landroid/webkit/WebResourceResponse;
    move-result-object v0
    if-eqz v0, :cond_brave_super
    return-object v0

    :cond_brave_super
    invoke-super {p0, p1, p2}, Landroid/webkit/WebViewClient;->shouldInterceptRequest(Landroid/webkit/WebView;Landroid/webkit/WebResourceRequest;)Landroid/webkit/WebResourceResponse;
    move-result-object v0
    return-object v0
.end method"""
new_method = new_method[1:]

matches = list(method_pattern.finditer(browser_text))
if len(matches) != 1:
    if "BraveAdblockManager;->shouldBlock" in browser_text:
        raise SystemExit("BrowserClient already appears patched; refusing to patch twice")
    raise SystemExit(f"Expected one BrowserClient.shouldInterceptRequest method; found {len(matches)}")
browser.write_text(method_pattern.sub(new_method, browser_text, count=1), encoding="utf-8")

main_text = main.read_text(encoding="utf-8")
needle = "    invoke-super {p0, p1}, Landroidx/appcompat/app/AppCompatActivity;->onCreate(Landroid/os/Bundle;)V\n"
injection = (
    needle
    + "    # Initialize filter parsing off the UI thread, before first-run redirects.\n"
    + "    invoke-static {p0}, Lcom/otonoj1301/ytcar/mod/BraveAdblockManager;->initializeAsync(Landroid/content/Context;)V\n"
)
if "BraveAdblockManager;->initializeAsync" in main_text:
    raise SystemExit("MainActivity already appears patched; refusing to patch twice")
if needle not in main_text:
    raise SystemExit("MainActivity onCreate insertion anchor not found")
main_text = main_text.replace(needle, injection, 1)
main.write_text(main_text, encoding="utf-8")

patched_browser = browser.read_text(encoding="utf-8")
patched_main = main.read_text(encoding="utf-8")
assert "BraveAdblockManager;->shouldBlock" in patched_browser
assert "MediaButtonHelper;->shouldInterceptAd" in patched_browser
assert "BraveAdblockManager;->initializeAsync" in patched_main
print("Patched BrowserClient Brave-first network decision and MainActivity async initialization.")
