#!/bin/bash
# Tests and builds launcher.apk in this folder.
set -euo pipefail
cd "$(dirname "$0")"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
src=src/local/firefly/launcher
mkdir "$tmp/checks"
javac --release 11 -d "$tmp/checks" $src/App.java $src/Favorites.java $src/Model.java test/Checks.java
java -cp "$tmp/checks" Checks

sdk=${ANDROID_HOME:-$HOME/Library/Android/sdk}
newest() { ls -d "$sdk/$1"/$2 2>/dev/null | sort -V | tail -1; }
tools=$(newest build-tools '[0-9]*[0-9]'); platform=$(newest platforms 'android-[0-9]*')
[ -x "$tools/d8" ] && [ -f "$platform/android.jar" ] || {
    echo "The Android SDK is missing. Install its build-tools and a platform, or set ANDROID_HOME." >&2; exit 1; }
"$tools/aapt2" compile --dir res -o "$tmp/res.zip"
"$tools/aapt2" link -o "$tmp/launcher.apk" -I "$platform/android.jar" --min-sdk-version 25 --target-sdk-version 25 \
    --manifest AndroidManifest.xml --java "$tmp/gen" "$tmp/res.zip"
mkdir "$tmp/classes"
# -parameters: without the names, d8 33 crashes on classes from newer Java versions.
javac -parameters -nowarn -Xlint:-options --release 11 -cp "$platform/android.jar" -d "$tmp/classes" \
    $src/*.java "$tmp"/gen/local/firefly/launcher/R.java
"$tools/d8" --release --min-api 25 --lib "$platform/android.jar" --output "$tmp" "$tmp"/classes/local/firefly/launcher/*.class
zip -qj "$tmp/launcher.apk" "$tmp/classes.dex"
"$tools/zipalign" -f 4 "$tmp/launcher.apk" "$tmp/aligned.apk"

# Android only installs an update signed with the same key, so keep this file.
key=${LAUNCHER_KEYSTORE:-$PWD/launcher.p12}
if [ ! -f "$key" ]; then
    [ -z "${LAUNCHER_KEYSTORE:-}" ] || { echo "No signing key at $key" >&2; exit 1; }
    keytool -genkeypair -keystore "$key" -storetype PKCS12 -storepass firefly -alias launcher \
        -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Firefly Home" 2>/dev/null
fi
"$tools/apksigner" sign --ks "$key" --ks-pass pass:firefly "$tmp/aligned.apk"
"$tools/apksigner" verify "$tmp/aligned.apk"
if "$tools/aapt2" dump permissions "$tmp/aligned.apk" | grep -q INTERNET; then
    echo "The launcher must not ask for internet access." >&2; exit 1; fi
mv "$tmp/aligned.apk" launcher.apk
echo "Built: $PWD/launcher.apk"
