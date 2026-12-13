#!/bin/zsh
set -euo pipefail
task_root="${0:A:h:h}"
cd "$task_root"
swift build --arch arm64 -c release --product Displayer
task_bin="$(swift build --arch arm64 -c release --show-bin-path)"
task_app="$task_root/build/Displayer.app"
icon_output="$task_root/build/icon-compiled"
icon_info="$task_root/build/icon-compiled-info.plist"
mkdir -p "$task_app/Contents/MacOS" "$task_app/Contents/Resources" "$icon_output"
xcrun actool --compile "$icon_output" --platform macosx --minimum-deployment-target 27.2 \
    --target-device mac --app-icon Displayer_Icon --output-partial-info-plist "$icon_info" \
    "$task_root/Displayer_Icon.icon"
cp "$task_bin/Displayer" "$task_app/Contents/MacOS/Displayer.new"
chmod 755 "$task_app/Contents/MacOS/Displayer.new"
mv -f "$task_app/Contents/MacOS/Displayer.new" "$task_app/Contents/MacOS/Displayer"
cp "$task_root/Resources/Info.plist" "$task_app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Merge '$icon_info'" "$task_app/Contents/Info.plist"
cp "$icon_output/Assets.car" "$icon_output/Displayer_Icon.icns" "$task_app/Contents/Resources/"
cp "$task_root/LICENSE" "$task_root/THIRD_PARTY_NOTICES.md" "$task_app/Contents/Resources/"
strip -S "$task_app/Contents/MacOS/Displayer"
cp -R "$task_root"/Resources/*.lproj "$task_app/Contents/Resources/"
chmod 755 "$task_app/Contents/MacOS/Displayer"
codesign --force --sign - --timestamp=none "$task_app"
codesign --verify --strict "$task_app"
print "앱 생성 완료: $task_app"
