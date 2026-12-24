from PIL import Image
import glob
out=Image.new('RGB',(1350,1070),'white')
for p,size,count in [('icons/',(1024,1024),3),('splash/',(1290,2796),3),('play/',(1024,500),2),('screenshots/iphone-',(1242,2688),5),('screenshots/android-',(1080,1920),5)]:
 files=sorted(glob.glob(p+'*.png'));assert len(files)==count
 for i,f in enumerate(files):
  im=Image.open(f);im.load();assert im.size==size and im.mode=='RGB',f
  if count==5:out.paste(im.resize((270,round(270*size[1]/size[0]))),(270*i,0 if 'iphone' in p else 590))
 print(p,count,size)
out.save('source/review.jpg',quality=95)
