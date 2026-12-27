"""Build the StationDesk application icon. Only needed to refresh the artwork."""
from pathlib import Path
from PIL import Image, ImageDraw

root = Path(__file__).parent
im = Image.new("RGBA", (256, 256))
mask = Image.new("L", im.size)
ImageDraw.Draw(mask).rounded_rectangle((0,0,255,255), 61, fill=255)
for y in range(256):
    for x in range(256):
        t=(x+y)/510
        im.putpixel((x,y),(255,int(201-116*t),int(113-27*t),mask.getpixel((x,y))))
d=ImageDraw.Draw(im)
ink="#1b111a"
d.rounded_rectangle((36,49,220,181),radius=23,outline=ink,width=16)
d.rounded_rectangle((82,196,174,211),radius=7,fill=ink)
d.rectangle((120,176,136,204),fill=ink)
d.line([(76,86),(104,113),(76,140)],fill=ink,width=16,joint="curve")
d.rounded_rectangle((126,126,180,141),7,fill=ink)
im.save(root/"StationDesk.ico", sizes=[(i,i) for i in [16,20,24,32,40,48,64,96,128,256]])
im.resize((64,64),Image.Resampling.LANCZOS).save(root/"Mark.png")
