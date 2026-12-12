"""Finder layout for the signed Ark app and Applications shortcut."""

# Hiding the extension adds FinderInfo to the app and breaks strict signature verification.
files = [defines["app"]]
symlinks = {"Applications": "/Applications"}
window_rect = ((200, 120), (520, 260))
icon_locations = {"Ark.app": (135, 116), "Applications": (385, 116)}
icon_size = 112
text_size = 14
format = "UDZO"
