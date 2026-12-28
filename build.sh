#!/bin/bash
# ./build.sh            build/Klil.app
# ./build.sh install    build, then copy to /Applications (replaces only an older Klil)
# ./build.sh dmg        build, then build/Klil-<version>.dmg and its SHA-256
# ./build.sh test [logic | snap <dir> | quit | stuck <app> <bundle id>]
#                       "quit" opens and closes TextEdit; run it on your own Mac, not in CI
set -euo pipefail
cd "$(dirname "$0")"
VERSION=2.1.0
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
FLAGS=(-O -swift-version 5 -target arm64-apple-macosx15.0)
LIB=(Sources/L10n.swift Sources/Measure.swift Sources/Health.swift Sources/Awake.swift Sources/Model.swift Sources/Views.swift)
CMD=${1:-build}
if [ "$CMD" = test ]; then
  swiftc "${FLAGS[@]}" "${LIB[@]}" test/main.swift -o "$T/t"
  KLIL_RESOURCES="$PWD/Resources" "$T/t" "${@:2}"; exit
fi
A="$T/Klil.app"; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources" build
swiftc "${FLAGS[@]}" "${LIB[@]}" Sources/main.swift -o "$A/Contents/MacOS/Klil"
strip -x "$A/Contents/MacOS/Klil"     # also drops local build paths
cp -R Resources/ "$A/Contents/Resources/"
cat > "$A/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.klil.app</string>
<key>CFBundleName</key><string>Klil</string>
<key>CFBundleDisplayName</key><string>Klil</string>
<key>LSHasLocalizedDisplayName</key><true/>
<key>CFBundleExecutable</key><string>Klil</string>
<key>CFBundleIconFile</key><string>Klil</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P
xattr -cr "$A"
codesign --force --sign - "$A"
place() {   # replace only something that really is Klil
  if [ -e "$1" ]; then
    [ "$(defaults read "$1/Contents/Info" CFBundleIdentifier)" = local.klil.app ] || { echo "$1 is not Klil, leaving it alone"; exit 1; }
    rm -rf "${1:?}"
  fi
  ditto "$A" "$1"; echo "built: $1"
}
place "$PWD/build/Klil.app"
case "$CMD" in
  install)
    # restart a running copy, or the old version stays open until the next login
    WAS=$(pgrep -f '^/Applications/Klil.app/' || true)
    place /Applications/Klil.app
    if [ -n "$WAS" ]; then
      kill $WAS; while kill -0 $WAS 2>/dev/null; do sleep 0.2; done
      open /Applications/Klil.app
    fi ;;
  dmg)
    mkdir "$T/dmg"; ditto "$A" "$T/dmg/Klil.app"; ln -s /Applications "$T/dmg/Applications"
    hdiutil create -quiet -ov -volname Klil -srcfolder "$T/dmg" -format UDZO "build/Klil-$VERSION.dmg"
    (cd build && shasum -a 256 "Klil-$VERSION.dmg" | tee "Klil-$VERSION.dmg.sha256") ;;
esac
