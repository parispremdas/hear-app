#!/bin/zsh
# Screenshots Hear on three iPhone simulators (SE, 12 mini, 17 Pro Max) across
# text sizes, the phone's own Larger Text setting, menu/About, light mode and
# upside down, using the test-build demo flags (sample captions, no
# microphone or model). Then checks that the phone's text setting changes
# nothing. Output: Tools/screenshots/out/*.png and sheet1/2.png.
# Needs the iOS 27.0 simulator runtime (27.1 only offers "iPhone Duo").
set -e
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
cd "${0:A:h}/../.."
OUT=Tools/screenshots/out; DD=${TMPDIR:-/tmp}/hear-sim-dd
mkdir -p $OUT
BID=com.parispremdas.hear
typeset -A SIM
for spec in "SE:iPhone-SE-3rd-generation" "mini:iPhone-12-mini" "ProMax:iPhone-17-Pro-Max"; do
  n=${spec%%:*}; t=${spec#*:}
  id=$(xcrun simctl list devices | grep "Hear-$n (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
  [[ -z "$id" ]] && id=$(xcrun simctl create "Hear-$n" com.apple.CoreSimulator.SimDeviceType.$t com.apple.CoreSimulator.SimRuntime.iOS-27-0)
  SIM[$n]=$id
done
xcodebuild -project Verbatim.xcodeproj -scheme Verbatim -sdk iphonesimulator \
  -destination "platform=iOS Simulator,id=${SIM[mini]}" -derivedDataPath $DD build -quiet
APP=$DD/Build/Products/Debug-iphonesimulator/Verbatim.app
for id in ${(v)SIM}; do
  xcrun simctl boot $id 2>/dev/null || true
  xcrun simctl bootstatus $id -b >/dev/null
  xcrun simctl status_bar $id override --time 9:41 --batteryState charged --batteryLevel 100 2>/dev/null || true
  xcrun simctl install $id $APP
done
shot() {  # name device phone-text-size args...
  local name=$1 id=${SIM[$2]} size=$3; shift 3
  xcrun simctl terminate $id $BID 2>/dev/null || true
  xcrun simctl ui $id content_size $size
  xcrun simctl launch $id $BID "$@" >/dev/null
  sleep 3
  rm -f $OUT/$name.png  # simctl refuses to overwrite
  xcrun simctl io $id screenshot $OUT/$name.png >/dev/null 2>&1
  echo "$name"
}
shot mini_default        mini large -HearDemo listening
shot mini_phoneHuge      mini accessibility-extra-extra-extra-large -HearDemo listening
shot mini_hearMax        mini accessibility-extra-extra-extra-large -HearDemo listening -textSize 8
shot SE_hearMax          SE large -HearDemo listening -textSize 8
shot SE_hearMin_paused   SE large -HearDemo paused -textSize 0
shot ProMax_default      ProMax large -HearDemo listening
shot mini_menu_phoneHuge mini accessibility-extra-extra-extra-large -HearDemo listening -HearDemoPanel menu
shot SE_menu_hearMax     SE large -HearDemo paused -HearDemoPanel menu -textSize 8
shot mini_about_hearMax  mini large -HearDemo paused -HearDemoPanel about -textSize 8
shot mini_flipped        mini large -HearDemo listening -HearFlipped YES
shot mini_light_paused   mini large -HearDemo paused -lightMode YES
shot SE_idle             SE accessibility-extra-extra-extra-large -HearDemo idle
shot SE_failed           SE large -HearDemo failed
shot SE_privacy          SE large -HearDemo paused -HearDemoPanel privacy
shot mini_licences       mini accessibility-extra-extra-extra-large -HearDemo paused -HearDemoPanel licences
shot mini_about_flipped  mini large -HearDemo paused -HearDemoPanel about -HearFlipped YES
# First launch, as Apple's reviewer and every new user see it: no demo flags.
xcrun simctl uninstall ${SIM[ProMax]} $BID 2>/dev/null || true
xcrun simctl install ${SIM[ProMax]} $APP
xcrun simctl uninstall ${SIM[SE]} $BID 2>/dev/null || true
xcrun simctl install ${SIM[SE]} $APP
shot ProMax_firstLaunch  ProMax large
shot SE_firstLaunch      SE accessibility-extra-extra-extra-large
python3 - "$OUT" <<'PY'
import sys
from PIL import Image, ImageChops
out = sys.argv[1]
a = Image.open(f"{out}/mini_default.png").convert("RGB")
b = Image.open(f"{out}/mini_phoneHuge.png").convert("RGB")
d = ImageChops.difference(a, b)
n = sum(1 for p in d.getdata() if max(p) > 16)
print(f"phone Larger Text at maximum vs normal: {n} pixels differ" + (" — independent" if n == 0 else " — NOT independent"))
groups = [["mini_default", "mini_phoneHuge", "mini_hearMax", "SE_hearMax", "SE_hearMin_paused", "ProMax_default"],
          ["mini_menu_phoneHuge", "SE_menu_hearMax", "mini_about_hearMax", "mini_flipped", "mini_light_paused", "SE_idle"],
          ["SE_failed", "SE_privacy", "mini_licences", "mini_about_flipped", "ProMax_firstLaunch", "SE_firstLaunch"]]
for k, names in enumerate(groups, 1):
    ims = [Image.open(f"{out}/{n}.png").convert("RGB") for n in names]
    ims = [im.resize((int(im.width * 900 / im.height), 900)) for im in ims]
    sheet = Image.new("RGB", (sum(i.width for i in ims) + 10 * (len(ims) - 1), 900), (128, 128, 128))
    x = 0
    for im in ims:
        sheet.paste(im, (x, 0)); x += im.width + 10
    sheet.save(f"{out}/sheet{k}.png")
sys.exit(0 if n == 0 else 1)
PY
