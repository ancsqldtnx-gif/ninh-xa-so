from pathlib import Path
from PIL import Image

SOURCE = Path("public/images/ninh-xa-logo.JPG")
OUTPUT_DIR = Path("public/images")
SIZES = (180, 192, 512)

if not SOURCE.is_file():
    raise SystemExit(f"Source logo not found: {SOURCE}")

with Image.open(SOURCE) as source:
    # The approved source artwork is square. Refuse to crop, pad, or distort it.
    if source.width != source.height:
        raise SystemExit(
            f"Source logo must be square; got {source.width}x{source.height}. "
            "No automatic crop or artwork modification is permitted."
        )
    image = source.convert("RGB")

OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
for size in SIZES:
    output = OUTPUT_DIR / f"ninh-xa-icon-{size}.png"
    image.resize((size, size), Image.Resampling.LANCZOS).save(
        output, format="PNG", optimize=True
    )
    print(f"Generated {output} from the unchanged square source ({image.width}x{image.height}).")
