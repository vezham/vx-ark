"""Shared first-install Finder window. Coordinates are in points."""

import plistlib
from pathlib import Path

app = Path(defines["app"])
with (app / "Contents/Info.plist").open("rb") as plist:
    info = plistlib.load(plist)
name = info.get("CFBundleIconFile") or info.get("CFBundleIconName") or "AppIcon"
if Path(name).name != name:
    raise ValueError("Expected a bundle icon filename")
icon = str(app / "Contents/Resources" / (name if name.endswith(".icns") else name + ".icns"))
if not Path(icon).is_file():
    raise FileNotFoundError(f"Missing disk image icon at {icon}")
background = defines["background"]

# vx-bot/NOTE: Hiding the extension writes FinderInfo and breaks strict signature checks.
files = [str(app)]
symlinks = {"Applications": "/Applications"}
window_rect = ((200, 120), (640, 422))
icon_locations = {app.name: (163, 195), "Applications": (477, 195)}
icon_size = 128
text_size = 12
format = "UDZO"
