#!/bin/zsh
# App Store screenshots: the real UI with sample captions (test-build flags,
# no microphone or model), on the 6.3-inch iPhone, the size App Store Connect
# requires ("iPhone with Dynamic Island, medium display", 1206x2622; it uses them
# for the other iPhones too). Output: AppStore/screenshots/.
set -e
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
cd "${0:A:h}/../.."
OUT=AppStore/screenshots; DD=${TMPDIR:-/tmp}/hear-sim-dd
mkdir -p $OUT
BID=com.parispremdas.hear
id=$(xcrun simctl list devices available | grep "iPhone 18 Pro (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
xcodebuild -project Verbatim.xcodeproj -scheme Verbatim -sdk iphonesimulator \
  -destination "platform=iOS Simulator,id=$id" -derivedDataPath $DD build -quiet
xcrun simctl boot $id 2>/dev/null || true
xcrun simctl bootstatus $id -b >/dev/null
xcrun simctl status_bar $id override --time 9:41 --batteryState charged --batteryLevel 100 \
  --dataNetwork wifi --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --operatorName "" 2>/dev/null || true
xcrun simctl install $id $DD/Build/Products/Debug-iphonesimulator/Verbatim.app
xcrun simctl ui $id content_size large
shot() { local name=$1; shift
  xcrun simctl terminate $id $BID 2>/dev/null || true
  xcrun simctl launch $id $BID "$@" >/dev/null
  sleep 3
  rm -f $OUT/$name.png  # simctl refuses to overwrite
  xcrun simctl io $id screenshot $OUT/$name.png >/dev/null 2>&1
  sips -g pixelWidth -g pixelHeight $OUT/$name.png | awk '/pixel/{printf "%s ", $2} END{print ""}' | sed "s/^/$name: /"
}
shot 1_live_captions  -HearDemo listening
shot 2_larger_text    -HearDemo listening -textSize 5
shot 3_pause_and_read -HearDemo paused
shot 4_light_mode     -HearDemo listening -lightMode YES
