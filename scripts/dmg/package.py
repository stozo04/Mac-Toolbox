import plistlib
import subprocess
import sys
import time
from pathlib import Path

from dmgbuild import build_dmg
from ds_store import DSStore
from mac_alias import Alias

VOLUME = "Mac Toolbox"
WIDTH, HEIGHT = 640, 374
ICON_Y = 197
POSITIONS = {"Toolbox.app": (158, ICON_Y), "Applications": (WIDTH - 158, ICON_Y)}


def verify(mount, background):
    app = mount / "Toolbox.app"
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    strings = app / "Contents/Resources/en.lproj/InfoPlist.strings"
    name = subprocess.check_output(["plutil", "-extract", "CFBundleDisplayName", "raw", strings], text=True)
    if name.strip() != VOLUME:
        raise SystemExit("Wrong app name in Finder")
    if (mount / "Applications").readlink() != Path("/Applications"):
        raise SystemExit("Wrong Applications shortcut")
    with DSStore.open(str(mount / ".DS_Store"), "r") as store:
        view = store["."]["icvp"]
        alias = Alias.from_bytes(view["backgroundImageAlias"])
        art = mount / ".background.tiff"
        if alias.volume.name != VOLUME or alias.target.filename != art.name or art.read_bytes() != background.read_bytes():
            raise SystemExit("Wrong installer background")
        if store["."]["icvl"] != (b"type", b"icnv") or view["arrangeBy"] != "none":
            raise SystemExit("Expected manual icon view in Finder")
        if any(store[item]["Iloc"] != point for item, point in POSITIONS.items()):
            raise SystemExit("Wrong installer icon layout")


def package(app, output):
    background = output.with_name("background.tiff")
    subprocess.run(["swift", Path(__file__).with_name("background.swift"), background,
                    str(WIDTH), str(HEIGHT), str(ICON_Y)], check=True)
    build_dmg(str(output), VOLUME, settings={
        "format": "UDZO",
        "files": [str(app)],
        "symlinks": {"Applications": "/Applications"},
        "background": str(background),
        "window_rect": ((200, 180), (WIDTH, HEIGHT)),
        "icon_locations": POSITIONS,
        "icon_size": 128,
        "text_size": 14,
    })
    result = subprocess.check_output(["diskutil", "image", "attach", "--plist", "--readOnly", "--nobrowse", output])
    volumes = plistlib.loads(result)["system-entities"]
    mount = Path(next(v["mount-point"] for v in volumes if "mount-point" in v))
    try:
        verify(mount, background)
    finally:
        for delay in (1, 2, 4):
            if subprocess.run(["hdiutil", "detach", "-quiet", mount]).returncode == 0:
                break
            time.sleep(delay)
        else:
            subprocess.run(["hdiutil", "detach", "-quiet", mount], check=True)


if __name__ == "__main__":
    package(*map(Path, sys.argv[1:]))
