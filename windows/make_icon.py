"""Render the ANO-Mac rotor mark as a multi-resolution Windows icon."""
from pathlib import Path
from PIL import Image, ImageDraw

im = Image.new("RGBA", (1000, 1000))
mask = Image.new("L", im.size)
ImageDraw.Draw(mask).rounded_rectangle((60, 60, 940, 940), 200, fill=255)
draw = ImageDraw.Draw(im)
stops = [(0, (68,116,172)), (120, (39,80,132)), (380, (19,47,89)), (1000, (6,16,37))]
for (start, a), (end, b) in zip(stops, stops[1:]):
    for y in range(start, end):
        color = tuple(round(i+(j-i)*(y-start)/(end-start)) for i, j in zip(a, b))
        draw.line((0,y,999,y), color)
im.putalpha(mask)
draw.rounded_rectangle((60,60,940,940), 200, outline="#7593b9", width=12)
for y, tint in [(310, "#3cf4fa"), (690, "#ff994c")]:
    for x in (310,690):
        draw.line((500,500,x,y), "#e5f4ff", 52)
        draw.ellipse((x-141,y-141,x+141,y+141), outline=tint, width=42)
        draw.ellipse((x-40,y-40,x+40,y+40), fill=tint)
draw.rounded_rectangle((410,390,590,610), 50, fill="#f43c50", outline="white", width=16)
draw.polygon([(500,430),(450,540),(500,520),(550,540)], fill="white")
im.save(Path(__file__).parent / "Sources/app.ico", sizes=[(n,n) for n in (16,32,48,64,128,256)])
