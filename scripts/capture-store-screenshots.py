#!/usr/bin/env python3
"""Capture App Store screenshots from a Debug build on a dedicated, booted simulator."""

import argparse
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory
import time
from urllib.request import urlopen


RECORD_URL = "https://wiki.tasuki.org/games/go/famous/1846.sgf"
OUTPUT = Path(__file__).resolve().parents[1] / ".build" / "store-screenshots"
ARTWORK_ASSETS = Path(__file__).resolve().with_name("store-screenshot-assets")


def simctl(*args, **kwargs):
    return subprocess.run(["xcrun", "simctl", *args], check=True, **kwargs)


def check_ipad_size(path):
    result = subprocess.run(
        ["sips", "-g", "pixelWidth", "-g", "pixelHeight", str(path)],
        check=True, capture_output=True, text=True,
    )
    dimensions = dict(re.findall(r"(pixelWidth|pixelHeight): (\d+)", result.stdout))
    size = dimensions.get("pixelWidth"), dimensions.get("pixelHeight")
    if size not in {("2064", "2752"), ("2048", "2732")}:
        raise ValueError(f"{path.name}: expected a portrait 13-inch iPad capture, got {' × '.join(str(n) for n in size)}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("simulator", help="UUID of the dedicated booted simulator")
    parser.add_argument("app", type=Path, help="Path to the Debug simulator DGS.app")
    parser.add_argument("--ipad-13", action="store_true", help="Capture portrait 13-inch iPad screenshots")
    args = parser.parse_args()
    app = args.app.resolve()
    with (app / "Info.plist").open("rb") as stream:
        app_id = plistlib.load(stream)["CFBundleIdentifier"]
    if not app_id.endswith(".dev"):
        parser.error("use the DGS Debug simulator build")

    output = OUTPUT / "ipad-13" if args.ipad_13 else OUTPUT
    output.mkdir(parents=True, exist_ok=True)
    record_path = OUTPUT / "Shusaku vs Gennan Inseki.sgf"
    if record_path.is_file():
        record = record_path.read_bytes()
    else:
        with urlopen(RECORD_URL, timeout=20) as response:
            record = response.read()
    moves = re.findall(rb";[BW]\[[a-s]{2}\]", record)
    if len(moves) < 127 or moves[126] != b";B[ji]":
        raise ValueError("The SGF does not match the expected move 127")
    record_path.write_bytes(record)

    # The board opens at the end of the supplied line. Keep the original
    # moves through 127 and use our own caption for the message view.
    position = "(;GM[1]FF[4]SZ[19]KM[0]PB[Honinbo Shusaku]PW[Gennan Inseki]"
    position += b"".join(moves[:127]).decode("ascii")
    scenes = [
        ("board", "01 Play Go.jpg", ""),
        ("list", "02 Your Move.jpg", ""),
        ("message", "03 In-game messages.jpg",
         "C[Shusaku's ear-reddening move, played at move 127 in 1846.]"),
    ]

    simctl("install", args.simulator, str(app))
    if not args.ipad_13:
        data = simctl("get_app_container", args.simulator, app_id, "data",
                      text=True, capture_output=True).stdout.strip()
        documents = Path(data) / "Documents"
        assets = documents / ARTWORK_ASSETS.name
        assets.mkdir(parents=True, exist_ok=True)
        for name in ("BlackBowl.png", "WhiteBowl.png"):
            shutil.copyfile(ARTWORK_ASSETS / name, assets / name)
        artwork = documents / "Go Board Artwork.png"
        if artwork.exists():
            artwork.unlink()

    simctl("ui", args.simulator, "appearance", "dark")
    simctl("status_bar", args.simulator, "override", "--time", "9:41",
           "--dataNetwork", "wifi", "--wifiMode", "active", "--wifiBars", "3",
           "--cellularMode", "active", "--cellularBars", "4",
           "--batteryState", "discharging", "--batteryLevel", "100")

    with TemporaryDirectory(dir=output) as temp:
        captures = Path(temp)
        for scene, filename, comment in scenes:
            export_artwork = scene == "board" and not args.ipad_13
            env = dict(os.environ, SIMCTL_CHILD_DGS_SCREENSHOT_SCENE=scene,
                       SIMCTL_CHILD_DGS_SCREENSHOT_SGF=position + comment + ")",
                       SIMCTL_CHILD_DGS_SCREENSHOT_EXPORT_ARTWORK="1" if export_artwork else "0")
            simctl("launch", "--terminate-running-process", args.simulator, app_id, env=env)
            time.sleep(5)
            path = captures / filename
            simctl("io", args.simulator, "screenshot", "--type=jpeg", str(path))
            if args.ipad_13:
                check_ipad_size(path)

        for path in captures.iterdir():
            path.replace(output / path.name)

        if not args.ipad_13:
            if not artwork.is_file():
                parser.exit(1, f"Saved screenshots to {output}, but the app did not export board artwork. "
                            "Rebuild DGS Debug from the current source and retry.\n")
            staged_artwork = captures / artwork.name
            shutil.copyfile(artwork, staged_artwork)
            staged_artwork.replace(output / artwork.name)
    print(output)


if __name__ == "__main__":
    main()
