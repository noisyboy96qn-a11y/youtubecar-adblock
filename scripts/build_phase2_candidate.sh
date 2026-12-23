#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="${WORK_DIR:-$ROOT/build/phase2}"
BASELINE_APK="${BASELINE_APK:-$ROOT/build/phase1/YoutubeCar-v17-BraveAdblock-POC.apk}"
BUILD_TOOLS_VERSION="${BUILD_TOOLS_VERSION:-35.0.0}"
ANDROID_PLATFORM="${ANDROID_PLATFORM:-35}"

: "${ANDROID_HOME:?ANDROID_HOME must be set}"
APKTOOL="$ANDROID_HOME/build-tools/$BUILD_TOOLS_VERSION"
ZIPALIGN="$APKTOOL/zipalign"
APKSIGNER="$APKTOOL/apksigner"
AAPT="$APKTOOL/aapt"
D8="$APKTOOL/d8"
ANDROID_JAR="$ANDROID_HOME/platforms/android-$ANDROID_PLATFORM/android.jar"

for tool in "$ZIPALIGN" "$APKSIGNER" "$AAPT" "$D8" "$ANDROID_JAR"; do
  test -e "$tool" || { echo "Missing Android build tool: $tool" >&2; exit 2; }
done
command -v javac >/dev/null
command -v zip >/dev/null
command -v unzip >/dev/null
command -v python3 >/dev/null

test -s "$BASELINE_APK" || { echo "Phase 1 baseline APK is missing" >&2; exit 2; }
for abi in arm64-v8a armeabi-v7a x86_64; do
  test -s "$WORK/native/$abi/libbrave_adblock_jni.so" || {
    echo "Missing Phase 2 JNI library for $abi" >&2
    exit 2
  }
done

EXPECTED_BASELINE_SHA256="5bfd1d23560b7e8f6b23edfd7279537be896c7dc87c4066b9773cf6e014013a6"
EXPECTED_PLAYER_BRIDGE_SHA256="8ada4ad2dac29ecf442dd9117e31b45c33c743ce2a723fd1697932893a391143"
EXPECTED_FILTER_SHA256="18bcc952024713a145487a77e722354b7e97848bbf146731f66e795ea6076323"

rm -rf "$WORK/java-classes" "$WORK/dex" "$WORK/out" "$WORK/package"
mkdir -p "$WORK/java-classes" "$WORK/dex" "$WORK/out" "$WORK/package"

echo "== Verify exact Phase 1 baseline =="
ACTUAL_BASELINE_SHA256="$(sha256sum "$BASELINE_APK" | cut -d' ' -f1)"
if [ "$ACTUAL_BASELINE_SHA256" != "$EXPECTED_BASELINE_SHA256" ]; then
  echo "Wrong baseline APK: expected $EXPECTED_BASELINE_SHA256, got $ACTUAL_BASELINE_SHA256" >&2
  exit 4
fi
sha256sum "$BASELINE_APK" | tee "$WORK/out/baseline-sha256.txt"

echo "== Verify frozen YouTube bridge and existing filter payload =="
python3 - "$BASELINE_APK" "$EXPECTED_PLAYER_BRIDGE_SHA256" "$EXPECTED_FILTER_SHA256" <<'PY'
import hashlib, sys, zipfile
apk, expected_js, expected_filter = sys.argv[1:]
with zipfile.ZipFile(apk) as z:
    names = set(z.namelist())
    required = {
        "classes.dex", "classes2.dex", "classes3.dex", "classes4.dex",
        "assets/player-bridge.js", "assets/brave-adblock-filters.txt",
        "AndroidManifest.xml",
        "lib/arm64-v8a/libbrave_adblock_jni.so",
        "lib/armeabi-v7a/libbrave_adblock_jni.so",
        "lib/x86_64/libbrave_adblock_jni.so",
    }
    missing = required - names
    if missing:
        raise SystemExit(f"Phase 1 APK missing required entries: {sorted(missing)}")
    js_hash = hashlib.sha256(z.read("assets/player-bridge.js")).hexdigest()
    filter_hash = hashlib.sha256(z.read("assets/brave-adblock-filters.txt")).hexdigest()
    if js_hash != expected_js:
        raise SystemExit(f"player-bridge.js hash mismatch: {js_hash}")
    if filter_hash != expected_filter:
        raise SystemExit(f"Filter asset hash mismatch: {filter_hash}")
    dex = z.read("classes.dex")
    for marker in (b"BraveAdblockManager", b"shouldBlock", b"MediaButtonHelper", b"initializeAsync"):
        if marker not in dex:
            raise SystemExit(f"Phase 1 DEX integration marker missing: {marker!r}")
    bridge = z.read("assets/player-bridge.js")
    assert bridge, "Empty Skip Ads bridge"
    print(f"player-bridge.js SHA-256: {js_hash}")
    print(f"brave-adblock-filters.txt SHA-256: {filter_hash}")
    print(f"Phase 1 DEX count: {sum(1 for n in names if n.startswith('classes') and n.endswith('.dex'))}")
PY

echo "== Compile Phase 2 Java/JNI adapter =="
mapfile -t JAVA_SOURCES < <(find "$ROOT/src" -type f -name '*.java' | sort)
test "${#JAVA_SOURCES[@]}" -eq 2
javac -encoding UTF-8 -source 8 -target 8 \
  -classpath "$ANDROID_JAR" \
  -d "$WORK/java-classes" \
  "${JAVA_SOURCES[@]}"
mapfile -t CLASS_FILES < <(find "$WORK/java-classes" -type f -name '*.class' | sort)
test "${#CLASS_FILES[@]}" -ge 3
"$D8" --release --min-api 28 --lib "$ANDROID_JAR" --output "$WORK/dex" "${CLASS_FILES[@]}"
test -s "$WORK/dex/classes.dex"
cp "$WORK/dex/classes.dex" "$WORK/package/classes4.dex"

echo "== Replace only Phase 2 JNI libraries and Java adapter DEX =="
PREALIGN="$WORK/out/YoutubeCar-v17-BraveAdblock-Phase2-prealign.apk"
cp "$BASELINE_APK" "$PREALIGN"

zip -q -d "$PREALIGN" \
  classes4.dex \
  lib/arm64-v8a/libbrave_adblock_jni.so \
  lib/armeabi-v7a/libbrave_adblock_jni.so \
  lib/x86_64/libbrave_adblock_jni.so

for abi in arm64-v8a armeabi-v7a x86_64; do
  mkdir -p "$WORK/package/lib/$abi"
  cp "$WORK/native/$abi/libbrave_adblock_jni.so" "$WORK/package/lib/$abi/libbrave_adblock_jni.so"
done

(
  cd "$WORK/package"
  zip -0 -q "$PREALIGN" classes4.dex \
    lib/arm64-v8a/libbrave_adblock_jni.so \
    lib/armeabi-v7a/libbrave_adblock_jni.so \
    lib/x86_64/libbrave_adblock_jni.so
)

echo "== Remove old APK signature metadata before re-signing =="
python3 - "$PREALIGN" <<'PY'
import re, subprocess, sys
apk = sys.argv[1]
listing = subprocess.check_output(["unzip", "-Z1", apk], text=True)
sig_entries = [
    name for name in listing.splitlines()
    if name.upper().startswith("META-INF/")
    and (name.upper().endswith((".SF", ".RSA", ".DSA", ".EC")) or name.upper() == "META-INF/MANIFEST.MF")
]
if sig_entries:
    subprocess.run(["zip", "-q", "-d", apk, *sig_entries], check=True)
print(f"Removed {len(sig_entries)} stale signature metadata entries.")
PY

echo "== Align APK and enforce 16 KiB native-library offsets =="
ALIGNED="$WORK/out/YoutubeCar-v17-BraveAdblock-Phase2-aligned.apk"
"$ZIPALIGN" -P 16 -f 4 "$PREALIGN" "$ALIGNED"
"$ZIPALIGN" -c -P 16 -v 4 "$ALIGNED"

echo "== Verify unchanged app payload and aligned JNI libraries =="
python3 - "$BASELINE_APK" "$ALIGNED" <<'PY'
import hashlib, sys, zipfile
base_path, new_path = sys.argv[1:]
replace = {
    "classes4.dex",
    "lib/arm64-v8a/libbrave_adblock_jni.so",
    "lib/armeabi-v7a/libbrave_adblock_jni.so",
    "lib/x86_64/libbrave_adblock_jni.so",
}
with zipfile.ZipFile(base_path) as base, zipfile.ZipFile(new_path) as new:
    new_names = set(new.namelist())
    for name in base.namelist():
        if name in replace or name.upper().startswith("META-INF/"):
            continue
        if name not in new_names:
            raise SystemExit(f"Untouched baseline entry disappeared: {name}")
        if base.read(name) != new.read(name):
            raise SystemExit(f"Untouched baseline entry changed: {name}")
    for abi in ("arm64-v8a", "armeabi-v7a", "x86_64"):
        name = f"lib/{abi}/libbrave_adblock_jni.so"
        info = new.getinfo(name)
        if info.compress_type != zipfile.ZIP_STORED:
            raise SystemExit(f"{name} is compressed")
        with open(new_path, "rb") as f:
            f.seek(info.header_offset)
            header = f.read(30)
        if header[:4] != bytes.fromhex("504b0304"):
            raise SystemExit(f"Invalid ZIP header for {name}")
        name_len = int.from_bytes(header[26:28], "little")
        extra_len = int.from_bytes(header[28:30], "little")
        offset = info.header_offset + 30 + name_len + extra_len
        if offset % 16384:
            raise SystemExit(f"{name} offset {offset} is not 16 KiB aligned")
        print(f"{name}: STORED, data offset={offset}, 16 KiB aligned")
    for name in ("assets/player-bridge.js", "assets/brave-adblock-filters.txt", "AndroidManifest.xml",
                 "classes.dex", "classes2.dex", "classes3.dex"):
        if base.read(name) != new.read(name):
            raise SystemExit(f"Frozen component changed: {name}")
    old_js = hashlib.sha256(base.read("assets/player-bridge.js")).hexdigest()
    new_js = hashlib.sha256(new.read("assets/player-bridge.js")).hexdigest()
    print(f"Frozen Skip Ads asset verified byte-for-byte: {new_js}")
    print(f"Untouched baseline payload verified. Replaced entries: {sorted(replace)}")
PY

echo "== Sign Phase 2 test candidate =="
KEYSTORE="$WORK/out/youtubecar-phase2-test.jks"
keytool -genkeypair -noprompt \
  -keystore "$KEYSTORE" \
  -storepass "phase2-changeit" \
  -keypass "phase2-changeit" \
  -alias "youtubecar-phase2" \
  -dname "CN=YouTubeCar Brave Adblock Phase 2,O=OpenAI Test,C=VN" \
  -keyalg RSA -keysize 2048 -validity 3650

FINAL="$WORK/out/YoutubeCar-v17-BraveAdblock-Phase2.apk"
"$APKSIGNER" sign \
  --ks "$KEYSTORE" \
  --ks-key-alias "youtubecar-phase2" \
  --ks-pass pass:phase2-changeit \
  --key-pass pass:phase2-changeit \
  --out "$FINAL" "$ALIGNED"
"$APKSIGNER" verify --verbose "$FINAL"
"$ZIPALIGN" -c -P 16 -v 4 "$FINAL"
"$AAPT" dump badging "$FINAL" > "$WORK/out/apk-badging.txt"
unzip -t "$FINAL" | tail -n 2

echo "== Verify signed candidate preserves frozen assets =="
python3 - "$BASELINE_APK" "$FINAL" <<'PY'
import hashlib, sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as base, zipfile.ZipFile(sys.argv[2]) as new:
    for name in ("assets/player-bridge.js", "assets/brave-adblock-filters.txt", "AndroidManifest.xml",
                 "classes.dex", "classes2.dex", "classes3.dex"):
        if base.read(name) != new.read(name):
            raise SystemExit(f"Frozen component changed after signing: {name}")
    print("Skip Ads bridge, filter payload, manifest and baseline DEX 1-3 are byte-identical.")
    print("Skip Ads SHA-256:", hashlib.sha256(new.read("assets/player-bridge.js")).hexdigest())
    print("Filter SHA-256:", hashlib.sha256(new.read("assets/brave-adblock-filters.txt")).hexdigest())
PY

sha256sum "$FINAL" | tee "$WORK/out/candidate-sha256.txt"
stat -c 'Candidate APK bytes: %s' "$FINAL" | tee "$WORK/out/candidate-size.txt"

cat > "$WORK/out/BUILD-NOTES.txt" <<NOTES
YouTubeCar v17 Brave Adblock — Phase 2 rebuild

Exact Phase 1 baseline SHA-256:
$EXPECTED_BASELINE_SHA256

Frozen assets:
- assets/player-bridge.js SHA-256: $EXPECTED_PLAYER_BRIDGE_SHA256
- assets/brave-adblock-filters.txt SHA-256: $EXPECTED_FILTER_SHA256

Phase 2 changes:
- Rust engine registry uses RwLock + Arc<Engine>; no global per-request Engine mutex.
- JNI accepts UTF-8 filter bytes through nativeCreateBytes.
- Java reads the existing Phase 1 filter asset as bytes and parses on a background thread.
- Main-frame URL context is retained when Referer is absent.
- Request classification covers Sec-Fetch-Dest, Sec-Fetch-Mode, Accept and common resource extensions.
- Initialization failure retries after a 30-second backoff.
- Atomic request/block/allow/error counters are available for diagnostics.
- The Phase 1 legacy domain blocker remains the caller's fallback on engine error.

Preservation guarantees:
- assets/player-bridge.js was verified byte-for-byte identical to Phase 1.
- Existing Phase 1 filter data was reused; no filter lists were refreshed.
- AndroidManifest.xml, baseline DEX 1-3, PlaybackService, YTCarService,
  media playback configuration, WebView configuration and all other APK entries
  were verified byte-for-byte unchanged, except signature metadata.
- Only classes4.dex and the three libbrave_adblock_jni.so ABI payloads were replaced.
- No Skip Ads script, injection hook, selector, observer, polling, mute or seek logic was edited.

Testing:
- Rust host tests and Clippy run in the workflow.
- ARM64, ARMv7 and x86_64 native builds run in parallel.
- APK signature, DEX entries, ZIP integrity, zipalign and 16 KiB native alignment are validated.
- Android Emulator smoke test is separate and non-blocking; real YouTube playback/ad tests require a physical phone.

Signing:
- Signed with a temporary Phase 2 test key.
- It cannot update an installed APK signed by a different key. Back up app data before uninstalling the previous test build.
- Do not use this temporary key for production distribution.

Candidate SHA-256: $(cut -d' ' -f1 "$WORK/out/candidate-sha256.txt")
NOTES

mkdir -p "$ROOT/dist"
cp "$FINAL" "$ROOT/dist/YoutubeCar-v17-BraveAdblock-Phase2.apk"
cp "$WORK/out/BUILD-NOTES.txt" "$ROOT/dist/PHASE2-BUILD-NOTES.txt"
cp "$WORK/out/candidate-sha256.txt" "$ROOT/dist/phase2-candidate-sha256.txt"
cp "$WORK/out/filter-sha256.txt" "$ROOT/dist/phase2-filter-sha256.txt" 2>/dev/null || true
echo "Phase 2 APK created: $ROOT/dist/YoutubeCar-v17-BraveAdblock-Phase2.apk"
