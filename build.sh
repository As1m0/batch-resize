#!/bin/zsh
# ./build.sh       test, build and install the app and its Finder Quick Action
# ./build.sh test  only run the test
set -euo pipefail
cd "${0:A:h}"

app="/Applications/Batch Resize.app"
action="$HOME/Library/Services/Batch Resize Images.workflow"
out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
swift=(xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0")

$swift Core.swift test/main.swift -o "$out/test"
"$out/test"
[[ ${1:-} == test ]] && exit

if pgrep -xq "Batch Resize"; then echo "Quit Batch Resize first, then run this again."; exit 1; fi

# App
new="$out/Batch Resize.app/Contents"
mkdir -p "$new/MacOS"
$swift -O Core.swift App.swift -o "$new/MacOS/Batch Resize"
mkdir -p "$new/Resources"
xcrun actool AppIcon.icon --compile "$new/Resources" --app-icon AppIcon --platform macosx \
	--minimum-deployment-target 14.0 --output-partial-info-plist "$out/icon.plist" > "$out/icon.log" || { cat "$out/icon.log"; exit 1; }
cat > "$new/Info.plist" <<'E'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>CFBundleIdentifier</key><string>local.batch-resize</string>
	<key>CFBundleName</key><string>Batch Resize</string>
	<key>CFBundleExecutable</key><string>Batch Resize</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>CFBundleIconName</key><string>AppIcon</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>1.0</string>
	<key>CFBundleVersion</key><string>1</string>
	<key>LSMinimumSystemVersion</key><string>14.0</string>
	<key>LSApplicationCategoryType</key><string>public.app-category.photography</string>
	<key>NSHighResolutionCapable</key><true/>
	<key>CFBundleDocumentTypes</key><array><dict>
		<key>CFBundleTypeName</key><string>Image</string>
		<key>CFBundleTypeRole</key><string>Viewer</string>
		<key>LSHandlerRank</key><string>Alternate</string>
		<key>LSItemContentTypes</key><array><string>public.image</string></array>
	</dict></array>
</dict></plist>
E
codesign --force --sign - "$out/Batch Resize.app"
rm -rf "$app"
ditto "$out/Batch Resize.app" "$app"

# Finder Quick Action: an Automator workflow that hands the selected images to the app
mkdir -p "$out/action/Contents/Resources"
cat > "$out/action/Contents/Info.plist" <<'E'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>NSServices</key><array><dict>
		<key>NSBackgroundColorName</key><string>background</string>
		<key>NSIconName</key><string>workflowCustomImage</string>
		<key>NSMenuItem</key><dict><key>default</key><string>Batch Resize…</string></dict>
		<key>NSMessage</key><string>runWorkflowAsService</string>
		<key>NSSendFileTypes</key><array><string>public.image</string></array>
	</dict></array>
</dict></plist>
E
cat > "$out/action/Contents/document.wflow" <<'E'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
	<key>AMApplicationBuild</key><string>534</string>
	<key>AMApplicationVersion</key><string>2.10</string>
	<key>AMDocumentVersion</key><string>2</string>
	<key>actions</key><array><dict>
		<key>action</key><dict>
			<key>AMAccepts</key><dict>
				<key>Container</key><string>List</string>
				<key>Optional</key><true/>
				<key>Types</key><array><string>com.apple.cocoa.string</string></array>
			</dict>
			<key>AMActionVersion</key><string>2.0.3</string>
			<key>AMApplication</key><array><string>Automator</string></array>
			<key>AMParameterProperties</key><dict>
				<key>COMMAND_STRING</key><dict/>
				<key>CheckedForUserDefaultShell</key><dict/>
				<key>inputMethod</key><dict/>
				<key>shell</key><dict/>
				<key>source</key><dict/>
			</dict>
			<key>AMProvides</key><dict>
				<key>Container</key><string>List</string>
				<key>Types</key><array><string>com.apple.cocoa.string</string></array>
			</dict>
			<key>ActionBundlePath</key><string>/System/Library/Automator/Run Shell Script.action</string>
			<key>ActionName</key><string>Run Shell Script</string>
			<key>ActionParameters</key><dict>
				<key>COMMAND_STRING</key><string>open -a "/Applications/Batch Resize.app" "$@"</string>
				<key>CheckedForUserDefaultShell</key><true/>
				<key>inputMethod</key><integer>1</integer>
				<key>shell</key><string>/bin/zsh</string>
				<key>source</key><string></string>
			</dict>
			<key>BundleIdentifier</key><string>com.apple.RunShellScript</string>
			<key>CFBundleVersion</key><string>2.0.3</string>
			<key>CanShowSelectedItemsWhenRun</key><false/>
			<key>CanShowWhenRun</key><true/>
			<key>Category</key><array><string>AMCategoryUtilities</string></array>
			<key>Class Name</key><string>RunShellScriptAction</string>
			<key>InputUUID</key><string>5E0B6C0E-7D0B-4B62-9E0E-3B1C0B6E1A01</string>
			<key>OutputUUID</key><string>5E0B6C0E-7D0B-4B62-9E0E-3B1C0B6E1A02</string>
			<key>UUID</key><string>5E0B6C0E-7D0B-4B62-9E0E-3B1C0B6E1A03</string>
			<key>UnlocalizedApplications</key><array><string>Automator</string></array>
			<key>arguments</key><dict/>
			<key>isViewVisible</key><integer>1</integer>
		</dict>
		<key>isViewVisible</key><integer>1</integer>
	</dict></array>
	<key>connectors</key><dict/>
	<key>workflowMetaData</key><dict>
		<key>inputTypeIdentifier</key><string>com.apple.Automator.fileSystemObject.image</string>
		<key>outputTypeIdentifier</key><string>com.apple.Automator.nothing</string>
		<key>presentationMode</key><integer>15</integer>
		<key>processesInput</key><false/>
		<key>serviceInputTypeIdentifier</key><string>com.apple.Automator.fileSystemObject.image</string>
		<key>serviceOutputTypeIdentifier</key><string>com.apple.Automator.nothing</string>
		<key>serviceProcessesInput</key><false/>
		<key>customImageFileExtension</key><string>png</string>
		<key>useAutomaticInputType</key><false/>
		<key>workflowTypeIdentifier</key><string>com.apple.Automator.servicesMenu</string>
	</dict>
</dict></plist>
E
# Menu icon: 64 pixels marked as 18 points, so it is sharp and menu-sized. Automator wants it both as a file and embedded.
icon="$out/action/Contents/Resources/workflowCustomImage.png"
"$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool" AppIcon.icon --export-image \
	--output-file "$icon" --platform macOS --rendition Default --width 64 --height 64 --scale 1 > /dev/null
sips -s dpiWidth 256 -s dpiHeight 256 "$icon" > /dev/null
plutil -insert workflowMetaData.customImageFileData -data "$(base64 -i "$icon")" "$out/action/Contents/document.wflow"

plutil -lint -s "$new/Info.plist" "$out"/action/Contents/{Info.plist,document.wflow}
mkdir -p "${action:h}"
rm -rf "$action"
ditto "$out/action" "$action"
/System/Library/CoreServices/pbs -update

echo "Installed. In Finder: select images, right-click, Quick Actions, Batch Resize…"
