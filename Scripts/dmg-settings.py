# Layout of the installer window, read by dmgbuild (see Scripts/package-release.sh).
# Positions are icon centres in points and must match Resources/Installer/background.svg.
app = defines["app"]  # noqa: F821
root = defines["root"]  # noqa: F821

format = "UDZO"
filesystem = "HFS+"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = root + "/Resources/Icon/AppIcon.icns"
background = root + "/Resources/Installer/background.png"  # background@2x.png is picked up beside it

window_rect = ((240, 180), (660, 420))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
arrange_by = None
icon_size = 128
text_size = 13
icon_locations = {"OpenLANScanner.app": (180, 215), "Applications": (480, 215)}
hide_extension = ["OpenLANScanner.app"]
