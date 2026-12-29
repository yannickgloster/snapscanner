"""Build the Finder drag-to-Applications image from the project root."""
from pathlib import Path
import shutil

import dmgbuild
from PIL import Image, ImageDraw, ImageFont

sources = Path("build/Driver Sources")
for pattern in ("sane-backends-*.tar.*", "libusb-*.tar.*", "sane-backends.rb", "libusb.rb"):
    if not list(sources.glob(pattern)):
        raise SystemExit(f"Missing {pattern} in {sources}. See BUILD.md.")
for item in ("Sources/button.c", "Sources/Wireless.c", "tools/driver.py",
             "Resources/ScanSnack-LICENSE.txt", "build.sh"):
    shutil.copyfile(item, sources / Path(item).name)

for scale in (1, 2):
    image = Image.new("RGB", (660 * scale, 380 * scale), "#f4f7fc")
    draw = ImageDraw.Draw(image)

    def label(y, text, size, color, bold=0):
        font = ImageFont.truetype("/System/Library/Fonts/HelveticaNeue.ttc", size * scale, index=bold)
        draw.text((330 * scale, y * scale), text, font=font, fill=color, anchor="mm")

    label(46, "Install ScanSnapper", 27, "#152949", 1)
    label(84, "Drag the scanner app into Applications.", 16, "#475974")
    for points in ([(284, 184), (376, 184)], [(356, 164), (376, 184), (356, 204)]):
        draw.line([(x * scale, y * scale) for x, y in points], fill="#2872eb", width=5 * scale)
    label(335, "Updating? Quit the previous app before replacing it.", 14, "#475974")
    image.save("build/Setup" + ("@2x" if scale == 2 else "") + ".png")

dmgbuild.build_dmg("build/ScanSnapper.dmg", "ScanSnapper", settings={
    "format": "UDZO",
    "files": ["build/ScanSnapper.app", str(sources)],
    "hide": ["Driver Sources"],
    "symlinks": {"Applications": "/Applications"},
    "icon": "Resources/Scanner.icns",
    "background": "build/Setup.png",
    "window_rect": ((160, 140), (660, 380)),
    "icon_size": 112,
    "text_size": 14,
    "icon_locations": {"ScanSnapper.app": (157, 184), "Applications": (503, 184)},
})
