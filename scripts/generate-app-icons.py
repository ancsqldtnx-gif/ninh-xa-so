from pathlib import Path
from PIL import Image

SOURCE = Path("public/images/ninh-xa-logo.JPG")
OUTPUT_DIR = Path("public/images")
SIZES = (180, 192, 512)

# The source JPEG contains a large white canvas around the rounded-square logo.
# Crop inward by about 42% (centered) so the logo fills the app-icon canvas.
# The original JPEG is never modified.
ZOOM_FACTOR = 1.42

if not SOURCE.is_file():
    raise SystemExit(f"Source logo not found: {SOURCE}")

with Image.open(SOURCE) as source:
    if source.width != source.height:
        raise SystemExit(
            f"Source logo must be square; got {source.width}x{source.height}. "
            "No distortion or padding is permitted."
        )

    image = source.convert("RGB")
    crop_size = max(1, round(min(image.size) / ZOOM_FACTOR))
    left = (image.width - crop_size) // 2
    top = (image.height - crop_size) // 2
    # Center-crop the surrounding white canvas, then scale to icon sizes.
    image = image.crop((left, top, left + crop_size, top + crop_size))

OUTPUT_DIR.mkdir(parents=True, exist_ok=True)
for size in SIZES:
    output = OUTPUT_DIR / f"ninh-xa-icon-{size}.png"
    image.resize((size, size), Image.Resampling.LANCZOS).save(
        output, format="PNG", optimize=True
    )
    print(
        f"Generated {output} with {ZOOM_FACTOR:.0%} zoom "
        f"from unchanged source {SOURCE}."
    )
