"""Use lossless WOFF2 copies of Inter for the Flutter web renderer."""

import json
from pathlib import Path
import subprocess
import sys


def pack_fonts(web: Path) -> None:
    assets = web / "assets"
    manifest = assets / "FontManifest.json"
    families = json.loads(manifest.read_text(encoding="utf-8"))
    inter = next(family for family in families if family["family"] == "Inter")
    for font in inter["fonts"]:
        source = Path(font["asset"])
        if source.suffix == ".woff2":
            continue
        # PDF export still reads the original TTFs directly.
        subprocess.run(["woff2_compress", assets / source], check=True)
        font["asset"] = source.with_suffix(".woff2").as_posix()
    manifest.write_text(json.dumps(families, separators=(",", ":")), encoding="utf-8")


if __name__ == "__main__":
    pack_fonts(Path(sys.argv[1]))
