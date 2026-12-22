#!/bin/bash
# Builds and starts the app on a Mac with the demo server and takes the pictures for the readme.
# It replaces the installed app and its settings, so run it on a CI machine, not on your own Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:-shots}"; mkdir -p "$OUT"
APP=com.dogukanurker.hub
T="$(mktemp -d)"

cat > "$T/windows.swift" <<'S'
// Lists the windows of the app: number, layer, width, height, x, y.
import CoreGraphics
let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
for w in all where w["kCGWindowOwnerName"] as? String == "Hub" {
    let b = w["kCGWindowBounds"] as! [String: Any]
    print(w["kCGWindowNumber"]!, w["kCGWindowLayer"]!, b["Width"]!, b["Height"]!, b["X"]!, b["Y"]!)
}
S
cat > "$T/prepare.swift" <<'S'
// Draws a plain wallpaper.
import AppKit
let size = NSSize(width: 2560, height: 1600)
let image = NSImage(size: size, flipped: false) { rect in
    NSGradient(colors: [NSColor(srgbRed: 0.13, green: 0.28, blue: 0.52, alpha: 1), NSColor(srgbRed: 0.35, green: 0.62, blue: 0.75, alpha: 1),
                        NSColor(srgbRed: 0.93, green: 0.80, blue: 0.70, alpha: 1)])!.draw(in: rect, angle: -60)
    return true
}
let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
let file = URL(fileURLWithPath: CommandLine.arguments[1])
try! png.write(to: file)
try! NSWorkspace.shared.setDesktopImageURL(file, for: NSScreen.main!, options: [:])
S
xcrun swiftc "$T/windows.swift" -o "$T/windows"
xcrun swiftc "$T/prepare.swift" -o "$T/prepare"
clang -fobjc-arc -framework AppKit tests/retina.m -o "$T/retina"
"$T/retina" & sleep 6
"$T/prepare" "$T/wallpaper.png"
defaults write com.apple.dock autohide -bool true; killall Dock || true

python3 tests/demo.py & trap 'kill $(jobs -p); rm -rf "$T"' EXIT

restart() { # width height containers
  pkill -x Hub || true; sleep 1
  defaults write $APP floatingOpen -bool true
  defaults write $APP showContainers -bool "$3"
  defaults write $APP "NSWindow Frame HubFloatingWindow" "60 150 $1 $2 0 0 1120 670 "
  open /Applications/Hub.app; sleep 7
}
floating() { # name width height containers
  restart "$2" "$3" "$4"
  screencapture -x -o -l "$("$T/windows" | awk '$2 == 3 { print $1; exit }')" "$OUT/$1.png"
}
click() { osascript -e 'tell application "System Events" to tell process "Hub" to click menu bar item 1 of menu bar 2' > /dev/null; sleep 3; }

./app/install.sh 127.0.0.1
sleep 3
for look in light dark; do
  osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $([ $look = dark ] && echo true || echo false)"
  sleep 2
  floating "small-$look" 210 290 false
  floating "wide-$look" 760 420 true
  restart 340 500 false
  click
  "$T/windows"
  screencapture -x "$OUT/desktop-$look.png"
  click
done

# The first start: no address yet, so the settings open.
pkill -x Hub || true; sleep 1
defaults delete $APP address
defaults write $APP floatingOpen -bool false
open /Applications/Hub.app; sleep 5
"$T/windows"
screencapture -x -o -l "$("$T/windows" | awk '$2 == 0 { print $1; exit }')" "$OUT/settings.png"
