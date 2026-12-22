"""Writes the installer window's .DS_Store. Run by dmg-layout.sh.

Icon positions must match dmgBackground in Sources/DesignSnapshots/main.swift.
"""
import sys
from ds_store import DSStore
from mac_alias import Alias

volume, output = sys.argv[1:]
WIDTH, HEIGHT, TITLE_BAR = 640, 400, 28

with DSStore.open(output, "w+") as store:
    store["."]["bwsp"] = {
        "WindowBounds": f"{{{{240, 200}}, {{{WIDTH}, {HEIGHT + TITLE_BAR}}}}}",
        "ShowSidebar": False, "ShowToolbar": False, "ShowStatusBar": False,
        "ShowPathbar": False, "ShowTabView": False, "ContainerShowSidebar": False,
        "PreviewPaneVisibility": False, "SidebarWidth": 0,
    }
    store["."]["icvp"] = {
        "viewOptionsVersion": 1, "arrangeBy": "none", "iconSize": 128.0, "textSize": 13.0,
        "labelOnBottom": True, "showIconPreview": True, "showItemInfo": False,
        "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0,
        "backgroundType": 2, "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
        "backgroundImageAlias": Alias.for_file(f"{volume}/.background/background.tiff").to_bytes(),
    }
    store["."]["vSrn"] = ("long", 1)
    store["."]["icvl"] = ("type", b"icnv")
    store["AwakeAndOnline.app"]["Iloc"] = (170, 176)
    store["Applications"]["Iloc"] = (470, 176)
    # Only visible with "show hidden files" on: keep them below the window.
    for index, name in enumerate([".background", ".DS_Store", ".VolumeIcon.icns", ".fseventsd"]):
        store[name]["Iloc"] = (120 + index * 140, 620)
