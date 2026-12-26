"""Finder layout for dmgbuild. These dependencies are used only for packaging."""
from pathlib import Path

app = Path(defines["app"])
files = [str(app)]
icon = str(app / "Contents/Resources/Baylet.icns")
symlinks = {"Applications": "/Applications"}
format = "UDZO"
filesystem = "HFS+"
size = "28M"
background = defines["art"]
window_rect = ((200, 160), (560, 336))
icon_locations = {"Baylet.app": (136, 172), "Applications": (424, 172)}
icon_size = 110.0
text_size = 13.0
default_view = "icon-view"
show_toolbar = False
show_sidebar = False
show_status_bar = False
show_pathbar = False
show_tab_view = False
