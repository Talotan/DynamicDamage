# SPDX-License-Identifier: GPL-3.0-or-later
import sys, glob, os
from PIL import Image, ImageDraw
out, files = sys.argv[1], sys.argv[2:]
cell=200; cols=6; rows=(len(files)+cols-1)//cols
sheet=Image.new("RGB",(cols*cell,rows*(cell+16)),(25,25,30))
d=ImageDraw.Draw(sheet)
for i,f in enumerate(files):
    try: im=Image.open(f).convert("RGBA")
    except Exception as e: print("skip",f,e); continue
    w,h=im.size; im.thumbnail((cell-8,cell-8))
    x=(i%cols)*cell; y=(i//cols)*(cell+16)
    bg=Image.new("RGBA",im.size,(25,25,30,255)); bg.alpha_composite(im)
    sheet.paste(bg.convert("RGB"),(x+4,y+4))
    d.text((x+4,y+cell),f"{os.path.basename(f)[:24]} {w}x{h}",fill=(220,220,220))
sheet.save(out)
