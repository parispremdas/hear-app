#!/bin/zsh
# Archives Hear for the App Store and, with --upload, sends it to App Store Connect.
#   Tools/appstore/release.sh 1.0 1            archive and export locally
#   Tools/appstore/release.sh 1.0 2 --upload   archive and upload
# Each upload needs a new build number; a new version number for each App Store
# release. Uploading only makes the build available to you in App Store Connect:
# nothing reaches the public until you submit it and Apple approves it.
set -e
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
cd "${0:A:h}/../.."
VERSION=${1:?version, e.g. 1.0}; BUILD=${2:?build number, e.g. 1}; MODE=local
[[ "$3" == "--upload" ]] && MODE=upload
ARCHIVE=AppStore/build/Hear.xcarchive
rm -rf $ARCHIVE AppStore/build/export
xcodebuild archive -project Verbatim.xcodeproj -scheme Verbatim -configuration Release \
  -destination 'generic/platform=iOS' -archivePath $ARCHIVE -allowProvisioningUpdates \
  MARKETING_VERSION=$VERSION CURRENT_PROJECT_VERSION=$BUILD -quiet
xcodebuild -exportArchive -archivePath $ARCHIVE -exportPath AppStore/build/export \
  -exportOptionsPlist Tools/appstore/export-$MODE.plist -allowProvisioningUpdates
echo "Hear $VERSION ($BUILD): $([[ $MODE == upload ]] && echo uploaded || echo exported to AppStore/build/export)"
