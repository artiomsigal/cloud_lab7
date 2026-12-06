import sys
from PIL import Image, ImageChops
PAD = 24
for path in sys.argv[1:]:
    im = Image.open(path).convert('RGB')
    bg = Image.new('RGB', im.size, im.getpixel((im.width - 1, im.height - 1)))
    diff = ImageChops.difference(im, bg).convert('L').point(lambda v: 255 if v > 24 else 0)
    l, t, r, b = diff.getbbox()
    box = (0, 0, min(im.width, r + PAD * 2), min(im.height, b + PAD))
    im.crop(box).save(path, optimize=True)
    print(path, im.size, '->', (box[2], box[3]))
