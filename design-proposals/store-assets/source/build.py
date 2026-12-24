from PIL import Image,ImageDraw,ImageOps,ImageFilter,ImageColor
import AppKit as A,ctypes as c,objc,glob,io,math
from pathlib import Path
ct=c.CDLL('/System/Library/Frameworks/CoreText.framework/CoreText')
for file in glob.glob('../../app/assets/fonts/*.ttf'):
 url=A.NSURL.fileURLWithPath_(str(Path(file).resolve()))
 ct.CTFontManagerRegisterFontsForURL(c.c_void_p(objc.pyobjc_id(url)),1,None)
def label(s,size,font='NotoSansDevanagari-Bold'):
 f=A.NSFont.fontWithName_size_(font,size)
 assert f,font
 t=A.NSAttributedString.alloc().initWithString_attributes_(s,{A.NSFontAttributeName:f,A.NSForegroundColorAttributeName:A.NSColor.whiteColor()})
 w,h=[int(x+size) for x in t.size()]
 b=A.NSBitmapImageRep.alloc().initWithBitmapDataPlanes_pixelsWide_pixelsHigh_bitsPerSample_samplesPerPixel_hasAlpha_isPlanar_colorSpaceName_bytesPerRow_bitsPerPixel_(None,w,h,8,4,True,False,A.NSDeviceRGBColorSpace,0,0)
 A.NSGraphicsContext.saveGraphicsState()
 A.NSGraphicsContext.setCurrentContext_(A.NSGraphicsContext.graphicsContextWithBitmapImageRep_(b))
 t.drawAtPoint_((size/2,size/2))
 A.NSGraphicsContext.restoreGraphicsState()
 m=Image.open(io.BytesIO(bytes(b.representationUsingType_properties_(A.NSBitmapImageFileTypePNG,{})))).getchannel('A')
 return m.crop(m.getbbox())
def grad(sz,a,b):
 return ImageOps.colorize(Image.linear_gradient('L').resize(sz),a,b)
def put(im,s,x,y,size,color,limit,font='NotoSansDevanagari-Bold',align='center'):
 m=label(s,size,font)
 if m.width>limit:m=m.resize((limit,round(m.height*limit/m.width)),Image.Resampling.LANCZOS)
 im.paste(color,(round(x-m.width/2 if align=='center' else x),round(y-m.height/2),round(x-m.width/2 if align=='center' else x)+m.width,round(y-m.height/2)+m.height),m)
def shape(*p):
 pts=[p[0]]
 for v in p[1:]:
  if len(v)==2:pts.append(v);continue
  a=pts[-1]
  for i in range(1,101):
   t=i/100;u=1-t
   pts.append(tuple(a[j]*u**3+3*v[j]*t*u*u+3*v[j+2]*t*t*u+v[j+4]*t**3 for j in [0,1]))
 mask=Image.new('L',(3072,3072));ImageDraw.Draw(mask).polygon([(round(x*3),round(y*3)) for x,y in pts],255)
 return mask.resize((1024,1024),Image.Resampling.LANCZOS)
def star(x,y,r):
 return shape((x,y-r),(x+r*.14,y-r*.32,x+r*.32,y-r*.14,x+r,y),(x+r*.32,y+r*.14,x+r*.14,y+r*.32,x,y+r),(x-r*.14,y+r*.32,x-r*.32,y+r*.14,x-r,y),(x-r*.32,y-r*.14,x-r*.14,y-r*.32,x,y-r))
bg=['#210E1A','#D2600F','#0B4645']
cream='#FFF5DA';gold='#F5C451'
S=(1024,1024)
for i,k in enumerate('ABC'):
 im=Image.new('RGB',S,bg[i])
 def fill(m,a,b=None):im.paste(grad(S,a,b) if b else Image.new('RGB',S,a),(0,0),m)
 if i==0:
  fill(shape((546,135),(550,300,710,314,688,470),(668,661,353,661,338,463),(327,326,450,257,546,135)),'#FFE677','#FF5905')
  fill(shape((469,359),(469,342,482,338,496,347),(603,414),(616,422,616,434,603,442),(495,508),(482,517,469,512,469,496)),bg[i])
  fill(shape((185,557),(385,687,639,687,839,557),(812,706,673,834,512,834),(351,834,212,706,185,557)),'#FFCA33','#EF4106')
  fill(shape((185,557),(385,687,639,687,839,557),(705,779,319,779,185,557)),'#FFD760')
 elif i==1:
  m=label('क',1100);m=m.resize((636,round(m.height*636/m.width)),Image.Resampling.LANCZOS)
  im.paste(cream,(194,302,830,302+m.height),m)
  fill(star(715,199,84),'#FFE082')
 else:
  fill(shape((192,266),(192,236,215,225,243,239),(474,365),(474,823),(243,698),(206,679,192,663,192,629)),cream)
  fill(shape((522,365),(753,239),(781,225,804,236,804,266),(804,629),(804,663,790,679,753,698),(522,823)),'#FFF098','#FF8D1B')
  fill(shape((402,432),(402,409,418,400,437,412),(635,530),(652,540,652,555,635,565),(437,683),(418,695,402,686,402,663)),bg[i])
 im.save('icons/'+k+'.png')
 sp=Image.new('RGB',(1290,2796),bg[i]);sp.paste(im.resize((432,432),Image.Resampling.LANCZOS),(429,1182));sp.save('splash/'+k+'.png')
icon=Image.open('icons/A.png')
mask=Image.new('L',S)
from PIL import ImageChops
mask=ImageChops.difference(icon,Image.new('RGB',S,bg[0])).convert('L').point(lambda x:min(255,x*6))
def brand(im,x,y,w):
 mark=round(w*.36);pos=(x,round(y-mark/2))
 im.paste(icon.resize((mark,mark)),pos,mask.resize((mark,mark)))
 put(im,'Kahani',x+mark,y,round(w*.185),cream,w-mark,'Poppins-Bold','left')
for k in 'AB':
 if k=='A':
  im=ImageOps.fit(Image.open('source/royal.png').convert('RGB'),(1024,500))
  brand(im,64,141,224)
  put(im,'आगे क्या हुआ?',76,242,67,cream,450,align='left')
  put(im,'अभी देखो।',76,333,76,'#FFC85B',430,align='left')
 else:
  im=grad((1024,500),'#101837','#23305E')
  for x,y,r,n in [(731,24,-9,'monsoon_letters'),(472,39,8,'mahabharat_untold'),(622,38,-1,'last_train')]:
   art=ImageOps.fit(Image.open('../../app/assets/art/series_'+n+'.webp').convert('RGB'),(222,402),centering=(.5,0))
   m=Image.new('L',art.size);ImageDraw.Draw(m).rounded_rectangle((0,0,221,401),23,255)
   art.putalpha(m);art=art.rotate(r,expand=True,resample=Image.Resampling.BICUBIC)
   im.paste(art,(x,y),art)
  brand(im,54,145,232)
  put(im,'हर मिज़ाज की',67,248,60,cream,408,align='left')
  put(im,'एक कहानी।',67,333,70,'#FFC85B',415,align='left')
 im.save('play/'+k+'.png')
slides=[
(4,'Instagram पर पहला भाग देखा?', 'अगला अभी देखो','Saw Part 1 on Instagram? Watch the next part now.','#3A0F20','#9B2830'),
(3,'छोटे वीडियो','बड़ी कहानियाँ','Big stories in short vertical videos.','#101633','#374F98'),
(5,'एक विज्ञापन देखो','3 भाग तक मुफ़्त पाओ','Watch one ad to unlock up to 3 parts for free.','#072A2D','#11796A'),
(6,'प्रीमियम पर खास सीरीज़','बिना विज्ञापन के','Premium unlocks exclusive series and ad-free viewing.','#2A102C','#77385F'),
(7,'कहानियाँ देखो','हिंदी और अंग्रेज़ी में','Watch stories in Hindi and English.','#36140B','#B4520C')]
for j,(src,head,line,en,top,bot) in enumerate(slides,1):
 shot=Image.open(glob.glob('../../screenshots/'+str(src)+'_*.png')[0]).convert('RGB')
 if src==3:shot=shot.crop((0,200,1080,2340))
 for platform,w,h in [('android',1080,1920),('iphone',1242,2688)]:
  im=grad((w,h),top,bot)
  scale=w/1080;ios=platform=='iphone'
  def n(a):return round(a*scale)
  d=ImageDraw.Draw(im,'RGBA')
  cy=n(1330 if ios else 1160)
  for radius in [649,687,775,787,930]:
   r=n(radius);d.ellipse((w//2-r,cy-r,w//2+r,cy+r),outline=(255,218,140,55),width=n(2))
  brand(im,n(414),n(103 if ios else 86),n(252))
  put(im,head,w//2,n(272 if ios else 229),n(91),cream,n(957))
  put(im,line,w//2,n(410 if ios else 356),n(109),'#FFD174',n(960))
  put(im,en,w//2,n(546 if ios else 476),n(40),'#FFF8ED',n(973),'Poppins-Medium')
  width=n(882 if ios else 848);y=n(658 if ios else 578);x=(w-width)//2
  height=round(width*shot.height/shot.width)
  shadow=Image.new('L',(w,h));ImageDraw.Draw(shadow).rounded_rectangle((x-n(21),y-n(14),x+width+n(21),y+height),n(92),175)
  im.paste((0,0,0),(0,0,w,h),shadow.filter(ImageFilter.GaussianBlur(n(36))))
  for edge,color in [(20,'#DBBFA5'),(17,'#715952'),(14,'#0D0B0B')]:
   e=n(edge);d.rounded_rectangle((x-e,y-e,x+width+e,y+height+e),n(66)+e,color)
  m=Image.new('L',(width,height));ImageDraw.Draw(m).rounded_rectangle((0,0,width-1,height-1),n(66),255)
  im.paste(shot.resize((width,height),Image.Resampling.LANCZOS),(x,y),m)
  im.save(f'screenshots/{platform}-{j}.png')
