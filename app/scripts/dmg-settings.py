# dmgbuild settings for Segue's DMG, used by release.sh:
#
#   dmgbuild -s dmg-settings.py -D app=<Segue.app> -D background=<background.png> Segue <out.dmg>
#
# The window's background comes from dmg-background.swift (with its @2x next to it), whose
# arrow runs between the icon places below. The volume icon is the app's, so the mounted disk
# image shows Segue's icon on the desktop instead of a blank disk.
import os.path

app = defines["app"]  # noqa: F821 (dmgbuild provides `defines`)
app_name = os.path.basename(app)

format = "UDZO"
filesystem = "APFS"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = os.path.join(app, "Contents", "Resources", "AppIcon.icns")

background = defines["background"]  # noqa: F821
# Tall enough for the labels when Finder also shows its path and status bars.
window_rect = ((200, 120), (640, 420))
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
default_view = "icon-view"
icon_size = 128
text_size = 13
icon_locations = {app_name: (170, 196), "Applications": (470, 196)}
