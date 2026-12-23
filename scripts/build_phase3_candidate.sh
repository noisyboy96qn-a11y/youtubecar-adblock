#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="${WORK_DIR:-$ROOT/build/phase3}"
BASELINE_APK="${BASELINE_APK:-$ROOT/build/phase2/YoutubeCar-v17-BraveAdblock-Phase2.apk}"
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
command -v keytool >/dev/null
command -v zip >/dev/null
command -v unzip >/dev/null
command -v python3 >/dev/null

test -s "$BASELINE_APK" || { echo "Phase 2 baseline APK is missing" >&2; exit 2; }

EXPECTED_PHASE2_SHA256="1212b45750d63c351f22c93ef4ad8f2fd2c0e440110ba1b7014616ff97b81380"
EXPECTED_PLAYER_BRIDGE_SHA256="8ada4ad2dac29ecf442dd9117e31b45c33c743ce2a723fd1697932893a391143"
EXPECTED_FILTER_SHA256="18bcc952024713a145487a77e722354b7e97848bbf146731f66e795ea6076323"

rm -rf "$WORK/java-classes" "$WORK/dex" "$WORK/out" "$WORK/package"
mkdir -p "$WORK/java-classes" "$WORK/dex" "$WORK/out" "$WORK/package"

echo "== Verify exact user-validated Phase 2 baseline =="
ACTUAL_BASELINE_SHA256="$(sha256sum "$BASELINE_APK" | cut -d' ' -f1)"
if [ "$ACTUAL_BASELINE_SHA256" != "$EXPECTED_PHASE2_SHA256" ]; then
  echo "Wrong Phase 2 baseline: expected $EXPECTED_PHASE2_SHA256, got $ACTUAL_BASELINE_SHA256" >&2
  exit 4
fi
sha256sum "$BASELINE_APK" | tee "$WORK/out/phase2-baseline-sha256.txt"

echo "== Verify frozen Skip Ads/filter assets and preserved native libraries =="
python3 - "$BASELINE_APK" "$EXPECTED_PLAYER_BRIDGE_SHA256" "$EXPECTED_FILTER_SHA256" <<'PY'
import hashlib, sys, zipfile
apk, expected_js, expected_filter = sys.argv[1:]
required = {
    "classes.dex", "classes2.dex", "classes3.dex", "classes4.dex",
    "assets/player-bridge.js", "assets/brave-adblock-filters.txt",
    "AndroidManifest.xml",
    "lib/arm64-v8a/libbrave_adblock_jni.so",
    "lib/armeabi-v7a/libbrave_adblock_jni.so",
    "lib/x86_64/libbrave_adblock_jni.so",
}
with zipfile.ZipFile(apk) as z:
    names = set(z.namelist())
    missing = required - names
    if missing:
        raise SystemExit(f"Phase 2 APK missing required entries: {sorted(missing)}")
    js_hash = hashlib.sha256(z.read("assets/player-bridge.js")).hexdigest()
    filter_hash = hashlib.sha256(z.read("assets/brave-adblock-filters.txt")).hexdigest()
    if js_hash != expected_js:
        raise SystemExit(f"Skip Ads bridge hash mismatch: {js_hash}")
    if filter_hash != expected_filter:
        raise SystemExit(f"Filter asset hash mismatch: {filter_hash}")
    print(f"Frozen player-bridge.js SHA-256: {js_hash}")
    print(f"Frozen filter asset SHA-256: {filter_hash}")
    print("Phase 2 baseline contains all three JNI ABI libraries.")
PY

echo "== Compile Phase 3 Java adapter =="
mapfile -t JAVA_SOURCES < <(find "$ROOT/src" -type f -name '*.java' | sort)
test "${#JAVA_SOURCES[@]}" -eq 3
javac -encoding UTF-8 -source 8 -target 8 \
  -classpath "$ANDROID_JAR" \
  -d "$WORK/java-classes" \
  "${JAVA_SOURCES[@]}"
mapfile -t CLASS_FILES < <(find "$WORK/java-classes" -type f -name '*.class' | sort)
test "${#CLASS_FILES[@]}" -ge 4
"$D8" --release --min-api 28 --lib "$ANDROID_JAR" --output "$WORK/dex" "${CLASS_FILES[@]}"
test -s "$WORK/dex/classes.dex"
cp "$WORK/dex/classes.dex" "$WORK/package/classes4.dex"

echo "== Replace only classes4.dex in the Phase 2 APK =="
PREALIGN="$WORK/out/YoutubeCar-v17-BraveAdblock-Phase3-prealign.apk"
cp "$BASELINE_APK" "$PREALIGN"
zip -q -d "$PREALIGN" classes4.dex
(
  cd "$WORK/package"
  zip -0 -q "$PREALIGN" classes4.dex
)

echo "== Remove prior APK signature metadata =="
python3 - "$PREALIGN" <<'PY'
import subprocess, sys
apk = sys.argv[1]
listing = subprocess.check_output(["unzip", "-Z1", apk], text=True)
sig_entries = [
    name for name in listing.splitlines()
    if name.upper().startswith("META-INF/")
    and (name.upper().endswith((".SF", ".RSA", ".DSA", ".EC"))
         or name.upper() == "META-INF/MANIFEST.MF")
]
if sig_entries:
    subprocess.run(["zip", "-q", "-d", apk, *sig_entries], check=True)
print(f"Removed {len(sig_entries)} prior signature metadata entries.")
PY

echo "== Align APK and verify 16 KiB native-library compatibility =="
ALIGNED="$WORK/out/YoutubeCar-v17-BraveAdblock-Phase3-aligned.apk"
"$ZIPALIGN" -P 16 -f 4 "$PREALIGN" "$ALIGNED"
"$ZIPALIGN" -c -P 16 -v 4 "$ALIGNED"

echo "== Verify Phase 3 changed no frozen or unrelated APK payload =="
python3 - "$BASELINE_APK" "$ALIGNED" <<'PY'
import hashlib, sys, zipfile
base_path, new_path = sys.argv[1:]
replaced = {"classes4.dex"}
with zipfile.ZipFile(base_path) as base, zipfile.ZipFile(new_path) as new:
    base_names = set(base.namelist())
    new_names = set(new.namelist())
    for name in base_names:
        if name in replaced or name.upper().startswith("META-INF/"):
            continue
        if name not in new_names:
            raise SystemExit(f"Unchanged Phase 2 entry disappeared: {name}")
        if base.read(name) != new.read(name):
            raise SystemExit(f"Unchanged Phase 2 entry was modified: {name}")
    for name in new_names:
        if name not in base_names and not name.upper().startswith("META-INF/"):
            raise SystemExit(f"Unexpected APK entry added: {name}")
    for name in (
        "assets/player-bridge.js", "assets/brave-adblock-filters.txt",
        "AndroidManifest.xml", "classes.dex", "classes2.dex", "classes3.dex",
        "lib/arm64-v8a/libbrave_adblock_jni.so",
        "lib/armeabi-v7a/libbrave_adblock_jni.so",
        "lib/x86_64/libbrave_adblock_jni.so",
    ):
        if base.read(name) != new.read(name):
            raise SystemExit(f"Frozen Phase 2 component changed: {name}")
    print("Only classes4.dex differs from the Phase 2 APK (plus signature metadata).")
    print("Skip Ads SHA-256:", hashlib.sha256(new.read("assets/player-bridge.js")).hexdigest())
    print("Filter SHA-256:", hashlib.sha256(new.read("assets/brave-adblock-filters.txt")).hexdigest())
PY

echo "== Sign Phase 3 test candidate =="
KEYSTORE="$WORK/out/youtubecar-phase3-test.jks"
keytool -genkeypair -noprompt \
  -keystore "$KEYSTORE" \
  -storepass "phase3-changeit" \
  -keypass "phase3-changeit" \
  -alias "youtubecar-phase3" \
  -dname "CN=YouTubeCar Brave Adblock Phase 3,O=OpenAI Test,C=VN" \
  -keyalg RSA -keysize 2048 -validity 3650

FINAL="$WORK/out/YoutubeCar-v17-BraveAdblock-Phase3.apk"
"$APKSIGNER" sign \
  --ks "$KEYSTORE" \
  --ks-key-alias "youtubecar-phase3" \
  --ks-pass pass:phase3-changeit \
  --key-pass pass:phase3-changeit \
  --out "$FINAL" "$ALIGNED"
"$APKSIGNER" verify --verbose "$FINAL"
"$ZIPALIGN" -c -P 16 -v 4 "$FINAL"
"$AAPT" dump badging "$FINAL" > "$WORK/out/apk-badging.txt"
unzip -t "$FINAL" | tail -n 2

echo "== Verify final signed APK preservation guarantees =="
python3 - "$BASELINE_APK" "$FINAL" <<'PY'
import hashlib, sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as base, zipfile.ZipFile(sys.argv[2]) as new:
    for name in (
        "assets/player-bridge.js", "assets/brave-adblock-filters.txt",
        "AndroidManifest.xml", "classes.dex", "classes2.dex", "classes3.dex",
        "lib/arm64-v8a/libbrave_adblock_jni.so",
        "lib/armeabi-v7a/libbrave_adblock_jni.so",
        "lib/x86_64/libbrave_adblock_jni.so",
    ):
        if base.read(name) != new.read(name):
            raise SystemExit(f"Frozen component changed after signing: {name}")
    print("Skip Ads bridge, filter payload, manifest, baseline DEX 1-3 and JNI libraries are byte-identical.")
    print("Skip Ads SHA-256:", hashlib.sha256(new.read("assets/player-bridge.js")).hexdigest())
    print("Filter SHA-256:", hashlib.sha256(new.read("assets/brave-adblock-filters.txt")).hexdigest())
PY

sha256sum "$FINAL" | tee "$WORK/out/candidate-sha256.txt"
stat -c 'Candidate APK bytes: %s' "$FINAL" | tee "$WORK/out/candidate-size.txt"

cat > "$WORK/out/PHASE3-BUILD-NOTES.txt" <<NOTES
YouTubeCar v17 Brave Adblock — Phase 3

Locked source:
- User-validated Phase 2 APK SHA-256: $EXPECTED_PHASE2_SHA256

Phase 3 change:
- Replaces the process-global main-frame URL with a per-WebView context store.
- Uses weak WebView keys to avoid retaining destroyed WebViews.
- Synchronizes reads/writes because WebView request callbacks may be concurrent.
- Clears stored context for non-HTTP(S) main-frame navigations.
- Keeps Referer as the preferred per-request source when present.

Regression and preservation checks:
- JVM tests cover multiple-WebView isolation, updates, clear, non-HTTP navigation and concurrent callbacks.
- APK comparison permits only classes4.dex and signature metadata to change.
- assets/player-bridge.js SHA-256 remains $EXPECTED_PLAYER_BRIDGE_SHA256.
- The exact Phase 2 filter asset is retained: $EXPECTED_FILTER_SHA256.
- AndroidManifest.xml, baseline DEX 1-3 and all three JNI libraries are byte-identical to Phase 2.
- No Skip Ads selectors, observers, polling, injection hooks, mute/seek logic or script were modified.
- WebView settings, PlaybackService, MediaSession, Android Auto Projection and UI remain inherited unchanged from Phase 2.

Validation:
- Java host regression tests run before packaging.
- Android DEX compilation, APK signature, ZIP integrity, zipalign and 16 KiB native offsets are checked.
- Physical-phone validation is still required for multi-WebView behavior, playback, blocking and Skip Ads.

Signing:
- Signed with a temporary Phase 3 test key.
- It cannot update an installation signed with a different key; back up app data before uninstalling the previous test build.
- Do not use this temporary key for production distribution.

Candidate SHA-256: $(cut -d' ' -f1 "$WORK/out/candidate-sha256.txt")
NOTES

mkdir -p "$ROOT/dist"
cp "$FINAL" "$ROOT/dist/YoutubeCar-v17-BraveAdblock-Phase3.apk"
cp "$WORK/out/PHASE3-BUILD-NOTES.txt" "$ROOT/dist/PHASE3-BUILD-NOTES.txt"
cp "$WORK/out/candidate-sha256.txt" "$ROOT/dist/phase3-candidate-sha256.txt"
echo "Phase 3 APK created: $ROOT/dist/YoutubeCar-v17-BraveAdblock-Phase3.apk"
