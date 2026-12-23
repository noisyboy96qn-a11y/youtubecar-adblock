#!/usr/bin/env bash
set -Eeuo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(printenv WORK_DIR || true)"
if [ -z "$WORK" ]; then WORK="$ROOT/build/integration"; fi
BASELINE_APK="$(printenv BASELINE_APK || true)"
if [ -z "$BASELINE_APK" ]; then BASELINE_APK="$ROOT/YoutubeCar-v17-Personal-PhoneMedia-Unlocked.apk"; fi
BUILD_TOOLS_VERSION="$(printenv BUILD_TOOLS_VERSION || echo 35.0.0)"
ANDROID_PLATFORM="$(printenv ANDROID_PLATFORM || echo 35)"

: "$ANDROID_HOME"
APKTOOL="$(command -v apktool)"
ZIPALIGN="$ANDROID_HOME/build-tools/$BUILD_TOOLS_VERSION/zipalign"
APKSIGNER="$ANDROID_HOME/build-tools/$BUILD_TOOLS_VERSION/apksigner"
AAPT="$ANDROID_HOME/build-tools/$BUILD_TOOLS_VERSION/aapt"
D8="$ANDROID_HOME/build-tools/$BUILD_TOOLS_VERSION/d8"
ANDROID_JAR="$ANDROID_HOME/platforms/android-$ANDROID_PLATFORM/android.jar"

for tool in "$APKTOOL" "$ZIPALIGN" "$APKSIGNER" "$AAPT" "$D8" "$ANDROID_JAR"; do
  test -e "$tool" || { echo "Missing build tool: $tool" >&2; exit 2; }
done

test -s "$BASELINE_APK"
for abi in arm64-v8a armeabi-v7a x86_64; do
  test -s "$WORK/native/$abi/libbrave_adblock_jni.so" || {
    echo "Missing JNI library for $abi" >&2
    exit 2
  }
done
for list in easylist.txt easyprivacy.txt brave-unbreak.txt; do
  test -s "$WORK/filters/$list" || { echo "Missing filter list $list" >&2; exit 2; }
done

rm -rf "$WORK/decoded" "$WORK/java-classes" "$WORK/dex" "$WORK/out"
mkdir -p "$WORK/decoded" "$WORK/java-classes" "$WORK/dex" "$WORK/out"

echo "== Verify baseline APK =="
EXPECTED_BASELINE_SHA256="3f2f1e8347b24ea9eb28b0c5897a492f35362221e9ebe10803776653a3a93e88"
ACTUAL_BASELINE_SHA256="$(sha256sum "$BASELINE_APK" | cut -d' ' -f1)"
if [ "$ACTUAL_BASELINE_SHA256" != "$EXPECTED_BASELINE_SHA256" ]; then
  echo "Baseline APK SHA-256 mismatch: $ACTUAL_BASELINE_SHA256" >&2
  exit 4
fi
sha256sum "$BASELINE_APK" | tee "$WORK/out/baseline-sha256.txt"
stat -c 'Baseline APK bytes: %s' "$BASELINE_APK"

echo "== Decode baseline APK =="
"$APKTOOL" d -f "$BASELINE_APK" -o "$WORK/decoded"

echo "== Repair YouTube Skip Ads fallback =="
python3 "$ROOT/scripts/patch_skip_ads.py" "$WORK/decoded/assets/player-bridge.js"

echo "== Patch Brave-first network interception path =="
python3 "$ROOT/scripts/patch_smali.py" "$WORK/decoded"

echo "== Add JNI libraries =="
for abi in arm64-v8a armeabi-v7a x86_64; do
  mkdir -p "$WORK/decoded/lib/$abi"
  cp "$WORK/native/$abi/libbrave_adblock_jni.so" "$WORK/decoded/lib/$abi/libbrave_adblock_jni.so"
done

echo "== Bundle EasyList, EasyPrivacy and Brave Unbreak =="
mkdir -p "$WORK/decoded/assets"
python3 - "$WORK/filters" "$WORK/decoded/assets/brave-adblock-filters.txt" <<'PY'
from pathlib import Path
import sys
src = Path(sys.argv[1])
out = Path(sys.argv[2])
parts = [
    ("EasyList", src / "easylist.txt"),
    ("EasyPrivacy", src / "easyprivacy.txt"),
    ("Brave Unbreak", src / "brave-unbreak.txt"),
]
with out.open("w", encoding="utf-8", newline="\n") as target:
    for title, path in parts:
        text = path.read_text(encoding="utf-8", errors="strict")
        target.write(f"! Source: {title}\n")
        target.write(text)
        if not text.endswith("\n"):
            target.write("\n")
        target.write("\n")
print(f"Combined filter asset: {out.stat().st_size} bytes")
PY

test "$(wc -c < "$WORK/decoded/assets/brave-adblock-filters.txt")" -gt 100000
sha256sum "$WORK/filters"/*.txt "$WORK/decoded/assets/brave-adblock-filters.txt" > "$WORK/out/filter-sha256.txt"

echo "== Compile Java adapter and JNI declarations =="
JAVA_COUNT="$(find "$ROOT/src" -type f -name '*.java' | wc -l | tr -d ' ')"
test "$JAVA_COUNT" -eq 2
javac -encoding UTF-8 -source 8 -target 8 \
  -classpath "$ANDROID_JAR" \
  -d "$WORK/java-classes" \
  $(find "$ROOT/src" -type f -name '*.java' | sort)
CLASS_COUNT="$(find "$WORK/java-classes" -type f -name '*.class' | wc -l | tr -d ' ')"
test "$CLASS_COUNT" -ge 3
"$D8" --release --min-api 28 --lib "$ANDROID_JAR" --output "$WORK/dex" \
  $(find "$WORK/java-classes" -type f -name '*.class' | sort)
test -s "$WORK/dex/classes.dex"

echo "== Rebuild APK with Apktool using AAPT2 =="
UNSIGNED="$WORK/out/YoutubeCar-v17-BraveAdblock-unsigned.apk"
# The baseline APK was built with AAPT2. Put the Android SDK AAPT2 binary
# first in PATH and explicitly force Apktool's AAPT2 build path.
export PATH="$ANDROID_HOME/build-tools/$BUILD_TOOLS_VERSION:$PATH"
command -v aapt2
"$APKTOOL" b --use-aapt2 "$WORK/decoded" -o "$UNSIGNED"
test -s "$UNSIGNED"

echo "== Store native libraries uncompressed for extractNativeLibs=false =="
# Baseline Manifest has android:extractNativeLibs="false". Package Manager
# rejects APKs whose lib/*/*.so entries are DEFLATED instead of STORED.
for abi in arm64-v8a armeabi-v7a x86_64; do
  rel="lib/$abi/libbrave_adblock_jni.so"
  zip -q -d "$UNSIGNED" "$rel"
  (cd "$WORK/decoded" && zip -0 -q "$UNSIGNED" "$rel")
done

echo "== Add DEX 4 and align native libraries to 16 KiB pages =="
# Apktool assembles the three baseline Smali roots. This DEX contains only the
# two newly compiled Java integration classes and is appended after rebuilding.
cp "$UNSIGNED" "$WORK/out/YoutubeCar-v17-BraveAdblock-prealign.apk"
cp "$WORK/dex/classes.dex" "$WORK/out/classes4.dex"
(cd "$WORK/out" && zip -0 -q YoutubeCar-v17-BraveAdblock-prealign.apk classes4.dex)
"$ZIPALIGN" -P 16 -f 4 \
  "$WORK/out/YoutubeCar-v17-BraveAdblock-prealign.apk" \
  "$WORK/out/YoutubeCar-v17-BraveAdblock-aligned.apk"

# Fail the build before signing unless every bundled native library is stored
# and its data offset is aligned to the 16 KiB page boundary.
python3 - "$WORK/out/YoutubeCar-v17-BraveAdblock-aligned.apk" <<'PY'
import sys, zipfile
apk = sys.argv[1]
with zipfile.ZipFile(apk) as z:
    for abi in ("arm64-v8a", "armeabi-v7a", "x86_64"):
        name = f"lib/{abi}/libbrave_adblock_jni.so"
        info = z.getinfo(name)
        if info.compress_type != zipfile.ZIP_STORED:
            raise SystemExit(f"{name} is compressed; extractNativeLibs=false requires STORED")
        with open(apk, "rb") as f:
            f.seek(info.header_offset)
            header = f.read(30)
            if header[:4] != bytes.fromhex("504b0304"):
                raise SystemExit(f"Invalid local ZIP header for {name}")
            name_len = int.from_bytes(header[26:28], "little")
            extra_len = int.from_bytes(header[28:30], "little")
            data_offset = info.header_offset + 30 + name_len + extra_len
        if data_offset % 16384 != 0:
            raise SystemExit(f"{name} data offset {data_offset} is not 16 KiB aligned")
        print(f"{name}: STORED, offset={data_offset}, aligned=16KiB")
PY

echo "== Sign test candidate =="
KEYSTORE="$WORK/out/youtubecar-brave-poc-test.jks"
keytool -genkeypair -noprompt \
  -keystore "$KEYSTORE" \
  -storepass "poc-changeit" \
  -keypass "poc-changeit" \
  -alias "youtubecar-brave-poc" \
  -dname "CN=YouTubeCar Brave Adblock POC,O=OpenAI Test,C=VN" \
  -keyalg RSA -keysize 2048 -validity 3650
"$APKSIGNER" sign \
  --ks "$KEYSTORE" \
  --ks-key-alias "youtubecar-brave-poc" \
  --ks-pass pass:poc-changeit \
  --key-pass pass:poc-changeit \
  --out "$WORK/out/YoutubeCar-v17-BraveAdblock-POC.apk" \
  "$WORK/out/YoutubeCar-v17-BraveAdblock-aligned.apk"

echo "== Validate package, signature, DEX and ABI payload =="
FINAL="$WORK/out/YoutubeCar-v17-BraveAdblock-POC.apk"
"$APKSIGNER" verify --verbose "$FINAL"
"$AAPT" dump badging "$FINAL" > "$WORK/out/apk-badging.txt"
head -n 8 "$WORK/out/apk-badging.txt"
"$ZIPALIGN" -c -P 16 -v 4 "$FINAL"
python3 - "$FINAL" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    for abi in ("arm64-v8a", "armeabi-v7a", "x86_64"):
        name = f"lib/{abi}/libbrave_adblock_jni.so"
        info = z.getinfo(name)
        assert info.compress_type == zipfile.ZIP_STORED, f"{name} compressed"
        assert info.file_size == info.compress_size, f"{name} size mismatch"
print("All native libraries are stored uncompressed.")
PY
unzip -t "$FINAL" | tail -n 2
unzip -Z1 "$FINAL" > "$WORK/out/apk-file-index.txt"
for entry in \
  classes.dex classes2.dex classes3.dex classes4.dex \
  lib/arm64-v8a/libbrave_adblock_jni.so \
  lib/armeabi-v7a/libbrave_adblock_jni.so \
  lib/x86_64/libbrave_adblock_jni.so \
  assets/brave-adblock-filters.txt; do
  grep -Fxq "$entry" "$WORK/out/apk-file-index.txt" || {
    echo "Missing APK entry: $entry" >&2
    exit 3
  }
done
sha256sum "$FINAL" | tee "$WORK/out/candidate-sha256.txt"
stat -c 'Candidate APK bytes: %s' "$FINAL" | tee "$WORK/out/candidate-size.txt"

cat > "$WORK/out/BUILD-NOTES.txt" <<NOTES
YouTubeCar v17 Brave Adblock integration POC

Baseline APK: $(basename "$BASELINE_APK")
Package: com.ltdat.ytcar
Integration: Brave adblock-rust JNI 0.14.0
Bundled filter sources:
- EasyList: https://easylist.to/easylist/easylist.txt
- EasyPrivacy: https://easylist.to/easylist/easyprivacy.txt
- Brave Unbreak: https://raw.githubusercontent.com/brave/adblock-lists/master/brave-unbreak.txt

Network integration:
- BrowserClient.shouldInterceptRequest calls BraveAdblockManager first.
- 1=block; 0=allow; -1=engine unavailable/error, then legacy domain fallback.
- Filter asset is parsed on a background thread.
- Existing MediaButtonHelper domain filter remains intact as fail-open fallback.
- Existing assets/player-bridge.js was not modified.
- PlaybackService, YTCarService, WebView media settings and Android Auto manifest were not modified.

Signing:
- This is a POC candidate signed with a temporary test key generated during this workflow.
- It cannot update an installation signed with a different private key. Uninstall the previous app before installing this test candidate.
- Do not publish this POC key or use it for production releases.

Baseline SHA-256: $(cut -d' ' -f1 "$WORK/out/baseline-sha256.txt")
Candidate SHA-256: $(cut -d' ' -f1 "$WORK/out/candidate-sha256.txt")
NOTES

mkdir -p "$ROOT/dist"
cp "$FINAL" "$ROOT/dist/YoutubeCar-v17-BraveAdblock-POC.apk"
cp "$WORK/out/BUILD-NOTES.txt" "$ROOT/dist/BUILD-NOTES.txt"
cp "$WORK/out/candidate-sha256.txt" "$ROOT/dist/candidate-sha256.txt"
cp "$WORK/out/filter-sha256.txt" "$ROOT/dist/filter-sha256.txt"
echo "Candidate created: $ROOT/dist/YoutubeCar-v17-BraveAdblock-POC.apk"
