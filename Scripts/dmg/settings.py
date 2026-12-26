# dmgbuild settings for the RutaWave disk image; make-dmg.sh passes the two paths with -D.
# Icon centres are repeated in background.swift.
import os.path

app = defines["app"]
background = defines["background"]

format = "UDZO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}

# The height includes the title bar, 32 pt on macOS 27.
window_rect = ((200, 200), (660, 432))
icon_size = 112
text_size = 13
icon_locations = {os.path.basename(app): (170, 193), "Applications": (490, 193)}
