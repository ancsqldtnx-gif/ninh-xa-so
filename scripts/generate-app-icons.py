from pathlib import Path
from PIL import Image, ImageOps

SOURCE = Path("public/images/ninh-xa-logo.JPG")
OUTPUT_DIR = Path("public/images")
OUTPUT_DIR.mkdir(parents=True, exist_ok=True)

image = Image.open(SOURCE).convert("RGB")
# Detect the saturated blue/gold logo itself, excluding the pale outer canvas.
saturation = image.convert("HSV").getchannel("S")
mask = saturation.point(lambda value: 255 if value >= 38 else 0)
bounds = mask.getbbox()
if not bounds:
    raise SystemExit("Could not detect the colored logo area in the source image.")

left, top, right, bottom = bounds
logo = image.crop(bounds)
# Fit without stretching. Extend only the narrow side edges to make a square icon.
width, height = logo.size
side = max(width, height)
new_width = round(width * side / height)
logo = logo.resize((new_width, side), Image.Resampling.LANCZOS)
if new_width < side:
    canvas = Image.new("RGB", (side, side), logo.getpixel((0, side // 2)))
    x = (side - new_width) // 2
    canvas.paste(logo, (x, 0))
    # Extend the image's own edge colors, not the removed white canvas.
    left_edge = logo.crop((0, 0, 1, side)).resize((x, side))
    right_edge = logo.crop((new_width - 1, 0, new_width, side)).resize((side - new_width - x, side))
    canvas.paste(left_edge, (0, 0))
    canvas.paste(right_edge, (x + new_width, 0))
    logo = canvas
elif new_width > side:
    x = (new_width - side) // 2
    logo = logo.crop((x, 0, x + side, side))

for size in (180, 192, 512):
    output = OUTPUT_DIR / f"ninh-xa-icon-{size}.png"
    logo.resize((size, size), Image.Resampling.LANCZOS).save(output, format="PNG", optimize=True)

print(f"Generated app icons from the unchanged source image; detected crop bounds: {bounds}")
