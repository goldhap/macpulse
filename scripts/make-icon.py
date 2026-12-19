from PIL import Image, ImageDraw, ImageFilter
import math, os
S=4096; img=Image.new("RGBA",(S,S),(0,0,0,0))
# squircle mask (macOS grid: 824/1024)
inset=0; box=[0,0,S,S]; rad=int(S*0.225)  # full-bleed: macOS masks it
mask=Image.new("L",(S,S),0); ImageDraw.Draw(mask).rounded_rectangle(box,radius=rad,fill=255)
# diagonal gradient navy -> blue -> teal
grad=Image.new("RGBA",(S,S))
px=grad.load()
c1=(8,24,58); c2=(10,110,255); c3=(0,199,190)
for y in range(0,S,4):
    for x in range(0,S,4):
        t=(x+y)/(2*S)
        if t<0.55:
            f=t/0.55; c=tuple(int(c1[i]+(c2[i]-c1[i])*f) for i in range(3))
        else:
            f=(t-0.55)/0.45; c=tuple(int(c2[i]+(c3[i]-c2[i])*f) for i in range(3))
        for dy in range(4):
            for dx in range(4): px[x+dx,y+dy]=c+(255,)
img.paste(grad,(0,0),mask)
d=ImageDraw.Draw(img,"RGBA")
# subtle grid dots inside
for gy in range(6):
    for gx in range(6):
        x=S*0.22+gx*S*0.112; y=S*0.22+gy*S*0.112; r=S*0.0035
        d.ellipse([x-r,y-r,x+r,y+r],fill=(255,255,255,14))
# top highlight
hl=Image.new("RGBA",(S,S),(0,0,0,0))
ImageDraw.Draw(hl).rounded_rectangle(box,radius=rad,fill=(255,255,255,38))
hl=hl.filter(ImageFilter.GaussianBlur(S*0.06))
hl.putalpha(hl.split()[3].point(lambda a:int(a*0.5)))
img.alpha_composite(Image.composite(hl,Image.new("RGBA",(S,S),(0,0,0,0)),mask))
d=ImageDraw.Draw(img,"RGBA")
# monitor screen outline
sx0,sy0,sx1,sy1=S*0.165,S*0.215,S*0.835,S*0.695
d.rounded_rectangle([sx0,sy0,sx1,sy1],radius=S*0.055,outline=(255,255,255,235),width=int(S*0.030))
# stand
d.line([(S*0.5,sy1),(S*0.5,S*0.775)],fill=(255,255,255,235),width=int(S*0.030))
d.line([(S*0.385,S*0.795),(S*0.615,S*0.795)],fill=(255,255,255,235),width=int(S*0.030))
for cx in (S*0.385,S*0.615):
    r=S*0.015; d.ellipse([cx-r,S*0.795-r,cx+r,S*0.795+r],fill=(255,255,255,235))
# pulse polyline with glow
pts=[(0.225,0.485),(0.355,0.485),(0.425,0.345),(0.505,0.615),(0.575,0.425),(0.62,0.485),(0.775,0.485)]
pts=[(x*S,y*S) for x,y in pts]
glow=Image.new("RGBA",(S,S),(0,0,0,0)); gd=ImageDraw.Draw(glow)
gd.line(pts,fill=(64,255,205,255),width=int(S*0.052),joint="curve")
glow=glow.filter(ImageFilter.GaussianBlur(S*0.022)); img.alpha_composite(glow)
d=ImageDraw.Draw(img,"RGBA")
d.line(pts,fill=(255,255,255,255),width=int(S*0.036),joint="curve")
for (x,y) in (pts[0],pts[-1]):
    r=S*0.018; d.ellipse([x-r,y-r,x+r,y+r],fill=(255,255,255,255))
# end dot mint
x,y=pts[-1]; r=S*0.030
d.ellipse([x-r,y-r,x+r,y+r],fill=(64,255,205,255),outline=(255,255,255,255),width=int(S*0.010))
# inner border
d.rounded_rectangle(box,radius=rad,outline=(255,255,255,70),width=int(S*0.006))
out=img.resize((1024,1024),Image.LANCZOS)
os.makedirs(os.path.expanduser("~/workspace/macpulse/Resources/AppIcon.iconset"),exist_ok=True)
out.save(os.path.expanduser("~/workspace/macpulse/Resources/AppIcon-1024.png"))
sizes=[16,32,128,256,512]
for sz in sizes:
    out.resize((sz,sz),Image.LANCZOS).save(os.path.expanduser(f"~/workspace/macpulse/Resources/AppIcon.iconset/icon_{sz}x{sz}.png"))
    out.resize((sz*2,sz*2),Image.LANCZOS).save(os.path.expanduser(f"~/workspace/macpulse/Resources/AppIcon.iconset/icon_{sz}x{sz}@2x.png"))
# menu bar template: black pulse on transparent 36x36 @2x-ish
mb=Image.new("RGBA",(144,144),(0,0,0,0)); md=ImageDraw.Draw(mb)
mp=[(8,72),(42,72),(58,34),(80,108),(96,56),(106,72),(136,72)]
md.line(mp,fill=(0,0,0,255),width=13,joint="curve")
for (x,y) in (mp[0],mp[-1]):
    md.ellipse([x-6,y-6,x+6,y+6],fill=(0,0,0,255))
mb.save(os.path.expanduser("~/workspace/macpulse/Resources/MenuBarIcon.png"))
print("icon done")
