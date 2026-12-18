#!/bin/zsh
# Builds and signs build/Glint.app. Needs only the Command Line Tools.
set -euo pipefail
cd "${0:A:h}/.."
VERSION=1.2.0
# Set GLINT_SIGN_ID to your own code signing certificate. Without one the app is signed ad hoc,
# which works, but macOS asks for Screen Recording again after every build.
SIGN_ID=${GLINT_SIGN_ID:-Nab Local Signing}
security find-identity -p codesigning | grep -qF "\"$SIGN_ID\"" || SIGN_ID=-
mkdir -p build
# The checks build has the test modes. It is never installed.
swift build -c release --product Glint --scratch-path .build/checks -Xswiftc -DGLINT_CHECKS > build/checks.log 2>&1 &
CHECKS_JOB=$!
swift build -c release --product Glint > build/build.log 2>&1 || { grep error: build/build.log; exit 1; }
wait $CHECKS_JOB || { grep error: build/checks.log; exit 1; }
BIN=$(swift build -c release --show-bin-path)/Glint
cp $(swift build -c release --scratch-path .build/checks --show-bin-path)/Glint build/GlintChecks
codesign -f --options runtime -s "$SIGN_ID" -i net.mathias.nab.checks build/GlintChecks
APP=build/Glint.app
mkdir -p $APP/Contents/MacOS $APP/Contents/Resources build/Glint.iconset
cp $BIN $APP/Contents/MacOS/Glint
strip -x $APP/Contents/MacOS/Glint 2>/dev/null
build/GlintChecks --icons build/Glint.iconset
iconutil -c icns build/Glint.iconset -o $APP/Contents/Resources/Glint.icns
cat > $APP/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>net.mathias.nab</string>
<key>CFBundleName</key><string>Glint</string>
<key>CFBundleExecutable</key><string>Glint</string>
<key>CFBundleIconFile</key><string>Glint</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<!-- Stops macOS caching about 70 MB of freed screenshot buffers inside Glint. -->
<key>LSEnvironment</key><dict><key>MallocLargeCache</key><string>0</string></dict>
<key>NSDownloadsFolderUsageDescription</key><string>Glint saves your screenshots here.</string>
</dict></plist>
PLIST
codesign -f --options runtime -s "$SIGN_ID" $APP
codesign --verify --strict $APP
[[ "$(codesign -dv $APP 2>&1)" == *flags=*runtime* ]] || { echo "hardened runtime is missing"; exit 1; }
if strings - $APP/Contents/MacOS/Glint | grep -q -- --check-capture; then echo "test modes are in the app"; exit 1; fi
echo "built $APP"
