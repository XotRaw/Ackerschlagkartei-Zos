from PIL import Image, ImageDraw, ImageFilter
# Erzeugt AppIcon.icns (braucht Pillow: pip install pillow). Nur nötig, wenn das Symbol geändert werden soll.
import struct, io, math
N=2048  # supersample
img=Image.new("RGBA",(N,N),(0,0,0,0))
m=int(N*100/1024); size=N-2*m; r=int(size*0.225)
# gradient
grad=Image.new("RGBA",(size,size))
gd=ImageDraw.Draw(grad)
c1=(38,198,218); c2=(30,90,220); c3=(98,60,200)
for y in range(size):
    t=y/size
    if t<0.6: a,b,tt=c1,c2,t/0.6
    else: a,b,tt=c2,c3,(t-0.6)/0.4
    gd.line([(0,y),(size,y)],fill=tuple(int(a[i]+(b[i]-a[i])*tt) for i in range(3))+(255,))
mask=Image.new("L",(size,size),0); ImageDraw.Draw(mask).rounded_rectangle([0,0,size-1,size-1],r,fill=255)
# shadow
sh=Image.new("RGBA",(N,N),(0,0,0,0)); ImageDraw.Draw(sh).rounded_rectangle([m,m+int(N*0.012),m+size,m+size+int(N*0.012)],r,fill=(0,0,0,110))
sh=sh.filter(ImageFilter.GaussianBlur(N*0.012)); img.alpha_composite(sh)
img.paste(grad,(m,m),mask)
d=ImageDraw.Draw(img)
# donut chart
cx,cy=N/2,N/2+N*0.02; R=size*0.34; w=size*0.12
segs=[(0.42,(255,255,255,255)),(0.23,(255,214,102,255)),(0.15,(255,140,120,255)),(0.20,(140,200,255,255))]
ang=-90
box=[cx-R,cy-R,cx+R,cy+R]
for frac,col in segs:
    e=ang+frac*360
    d.pieslice(box,ang+1.2,e-1.2,fill=col)
    ang=e
d.ellipse([cx-R+w,cy-R+w,cx+R-w,cy+R-w],fill=(0,0,0,0))
# cut inner hole properly
hole=Image.new("L",(N,N),0); ImageDraw.Draw(hole).ellipse([cx-R+w,cy-R+w,cx+R-w,cy+R-w],fill=255)
inner=img.crop((0,0,N,N)); 
img.paste(grad.resize((size,size)), (m,m), Image.composite(mask.resize((size,size)), Image.new("L",(size,size),0), hole.crop((m,m,m+size,m+size))))
# sparkle
def star(x,y,s,col):
    pts=[]
    for i in range(8):
        a=math.pi/4*i - math.pi/2; rr=s if i%2==0 else s*0.28
        pts.append((x+rr*math.cos(a),y+rr*math.sin(a)))
    d.polygon(pts,fill=col)
d=ImageDraw.Draw(img)
star(cx+R*0.95,cy-R*1.0,size*0.085,(255,255,255,255))
star(cx+R*1.25,cy-R*0.55,size*0.04,(255,255,255,220))
star(cx,cy,size*0.07,(255,255,255,255))
img=img.resize((1024,1024),Image.LANCZOS)
img.save("icon1024.png")
def png(sz):
    b=io.BytesIO(); img.resize((sz,sz),Image.LANCZOS).save(b,"PNG"); return b.getvalue()
entries=[(b"icp4",16),(b"icp5",32),(b"icp6",64),(b"ic07",128),(b"ic08",256),(b"ic09",512),(b"ic10",1024),(b"ic11",32),(b"ic12",64),(b"ic13",256),(b"ic14",512)]
body=b"".join(t+struct.pack(">I",len(p)+8)+p for t,p in ((t,png(s)) for t,s in entries))
open("AppIcon.icns","wb").write(b"icns"+struct.pack(">I",len(body)+8)+body)
print(len(body))
