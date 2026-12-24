from pathlib import Path
from html import escape
fields=[('App title',30),('Play short description',80),('iOS subtitle',30),('iOS keywords',100),('iOS promotional text',170),('Full description',4000)]
en=['Kahani – Short Video Stories','Saw Part 1 on Instagram? Watch the next part now in Hindi or English.','Hindi & English mini series','mythology,suspense,romance,horror,history,facts,motivation,devotional,drama,episodes','Did the story stop just as it got interesting? Find it on Kahani and watch the next part now. Watch free with ads or go ad-free with Premium.',"""Saw Part 1 on Instagram? Find the story on Kahani and go straight to Part 2. No need to wait for the next post.

A story for your break
Watch short vertical videos in Hindi and English. Try a 1–2 minute episode on your tea break, or settle in and watch several parts in order. Pick up where you left off when you come back.

What are you in the mood for?
• Explore mythology, history and devotional stories.
• Follow a romance, unravel a mystery or try a horror series.
• Discover surprising facts or find a little motivation.

Watch free with ads
When the option appears, watch one full ad to unlock up to three eligible parts of the same series for free.

Kahani Premium
Unlock every available part, watch without ads and enjoy exclusive series for Premium members."""]
hi=['Kahani – छोटी वीडियो कहानियाँ','Instagram पर पहला भाग देखा? अगला भाग अभी देखो, हिंदी या अंग्रेज़ी में।','हिंदी और अंग्रेज़ी में सीरीज़','पौराणिक,रहस्य,रोमांस,डरावनी,इतिहास,भक्ति,प्रेरणा,तथ्य,प्रेम,कथा','कहानी दिलचस्प मोड़ पर रुक गई? Kahani पर अगला भाग अभी देखो। विज्ञापनों के साथ मुफ़्त देखो या प्रीमियम लेकर बिना विज्ञापन के पूरी सीरीज़ देखो।',"""Instagram पर पहला भाग देखा? Kahani पर उसी कहानी का नाम खोजो और दूसरा भाग अभी देखो। अगली पोस्ट का इंतज़ार क्यों करना?

चाय के साथ एक कहानी
हिंदी और अंग्रेज़ी में छोटे वीडियो देखो। फ़ोन सीधा रखो और चाय की चुस्कियों के बीच 1–2 मिनट का एक भाग देख लो। वक़्त है तो अगले भाग भी देखो। बाद में लौटो तो वहीं से शुरू करो जहाँ छोड़ा था।

आज क्या देखने का मन है?
• पौराणिक कथाएँ, इतिहास के किस्से और भक्ति की कहानियाँ देखो।
• किसी प्रेम कहानी में खो जाओ, कोई रहस्य सुलझाओ या डरावनी सीरीज़ देखो।
• दिलचस्प तथ्य जानो या किसी की जीत की कहानी से प्रेरणा लो।

विज्ञापनों के साथ मुफ़्त देखो
जहाँ यह विकल्प मिले, एक पूरा विज्ञापन देखकर उसी सीरीज़ के अगले 3 भाग तक मुफ़्त में अनलॉक करो।

कहानी प्रीमियम
सभी उपलब्ध भाग अनलॉक करो। बिना विज्ञापन के देखो और उन खास सीरीज़ का आनंद लो जो सिर्फ़ प्रीमियम सदस्यों के लिए हैं।"""]
md='# Kahani · Store listing samples\n\nCounts include spaces, punctuation and internal line breaks (Unicode code points).\n'
for lang,values in [('English',en),('हिंदी',hi)]:
 md+='\n## '+lang+'\n'
 for (field,limit),v in zip(fields,values):
  assert len(v)<=limit,(field,len(v),v)
  md+=f'\n### {field} ({len(v)}/{limit})\n\n{v}\n'
Path('listing.md').write_text(md)
rationales=['A play symbol inside a diya flame pairs the warmth of storytelling with an unmistakable video cue.','A spark above क makes the Hindi initial stand out on a saffron home-screen tile.','Two open pages frame a play symbol that reads across both languages.']
Path('icons/rationale.md').write_text('\n\n'.join(f'**Concept {k} · {name}** — {reason}' for k,name,reason in zip('ABC',['Diya','First letter','Open book'],rationales))+'\n')
page="""<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Kahani · Store review</title><style>
*{box-sizing:border-box}body{margin:0;background:#fffaf2;color:#291624;font:16px/1.55 -apple-system,BlinkMacSystemFont,Arial,sans-serif}main{max-width:1390px;margin:auto;padding:4vw}header{display:flex;align-items:center;gap:25px}header img{width:96px;border-radius:24px}h1,h2,h3,p{margin:0}h1{font:600 clamp(37px,5vw,70px)/1.15 Georgia;letter-spacing:-.04em}small,b{font-size:12px;color:#a14508;letter-spacing:.11em;text-transform:uppercase;font-weight:700}h2{margin-top:52px;border-top:1px solid #d8cfc3;padding-top:21px;font-size:26px;letter-spacing:-.03em}p{color:#64525a;margin-top:8px}a{color:#a14508}img{display:block;width:100%;border-radius:12px}a:hover img{outline:3px solid #d2600f;outline-offset:3px}
.grid{display:grid;grid-template-columns:repeat(var(--cols,2),minmax(0,1fr));gap:18px;margin-top:20px}.concept{background:#f6ecdd;padding:20px;border-radius:20px}.pair{display:flex;align-items:center;gap:10%;margin:18px 0}.pair>div{width:54%}.pair>a{width:36%}.pair>div>a img{border-radius:23%}.masks{margin-top:15px;display:flex;gap:10px;justify-content:center}.masks img{width:48px;height:48px}.masks img:first-child{border-radius:50%}h3{font-size:19px;margin:5px 0 11px}figure{margin:0}figcaption{margin-top:9px;font-weight:600;font-size:14px}.copy{white-space:pre-line;overflow-wrap:anywhere;background:white;padding:22px;border:1px solid #ecdfce;border-radius:14px}.copy div{margin-bottom:20px}.copy div:last-child{margin:0}aside{margin:26px 0;background:#351323;color:#fff6de;padding:20px 24px;border-radius:16px}aside strong{color:#ffcf68}
@media(max-width:950px){.concept{padding:12px}.masks{flex-wrap:wrap}.screens{overflow:auto;grid-template-columns:repeat(5,200px)}}@media(max-width:730px){.grid:not(.screens){grid-template-columns:1fr}.pair{max-width:320px;margin:auto}header img{width:65px}header{gap:14px}h2{margin-top:32px}}
</style><main><header><img src="icons/A.png" alt=""><div><small>India · Owner review · Samples only</small><h1>Kahani</h1></div></header>
<aside><strong>Recommended pairing &nbsp; A + A</strong> &nbsp; The diya stays legible at 48 px. The portrait and the question “आगे क्या हुआ?” give viewers a reason to watch the next part.</aside>
<h2>01 &nbsp; App identity</h2><p>Icons are 1024 × 1024. Compare the 48 px circle and squircle with each 1290 × 2796 splash. Select any image to open the full PNG.</p><div class="grid" style="--cols:3">"""
def pic(path,title):
 assert Path(path).exists()
 return f'<a href="{path}"><img src="{path}" alt="{title}"></a>'
for k,name,reason in zip('ABC',['Diya','First letter','Open book'],rationales):
 icon='icons/'+k+'.png'
 page+=f'<article class="concept"><b>Concept {k}</b><h3>{name}</h3><div class="pair"><div>{pic(icon,name)}<div class="masks">{pic(icon,"Circle")}{pic(icon,"Squircle")}</div></div>{pic("splash/"+k+".png",name+" splash")}</div><p>{reason}</p></article>'
page+='</div><h2>02 &nbsp; Google Play feature graphics</h2><p>1024 × 500 · Both versions use the diya mark.</p><div class="grid">'
for k,name in zip('AB',['The cliffhanger · Original campaign illustration','The collection · Existing series covers']):
 page+=f'<figure>{pic("play/"+k+".png",name)}<figcaption>{k} &nbsp; {name}</figcaption></figure>'
page+='</div><h2>03 &nbsp; Store screenshots</h2><p>Hindi first, with English below. Each frame uses a crop of the supplied app capture.</p>'
for platform,title in [('iphone','iPhone 6.5″ · 1242 × 2688'),('android','Android · 1080 × 1920')]:
 page+=f'<h3 style="margin-top:28px">{title}</h3><div class="grid screens" style="--cols:5">'
 for j,name in enumerate(['Next part','Short stories','Ad unlock','Premium','Languages'],1):
  page+=f'<figure>{pic(f"screenshots/{platform}-{j}.png",name)}<figcaption>0{j} &nbsp; {name}</figcaption></figure>'
 page+='</div>'
page+='<p>Before publication, verify episode lengths and refresh the captures to match the launch build. The sample catalog shows longer episodes and the early-access screen shows a single unlock.</p><h2>04 &nbsp; Store copy</h2><p><a href="listing.md">Open both listings</a> · Counts include spaces and line breaks.</p><div class="grid">'
for lang,title,values in [('hi','हिंदी',hi),('en','English',en)]:
 page+=f'<section class="copy" lang="{lang}"><h3>{title}</h3>'
 for (field,limit),v in zip(fields,values):
  page+=f'<div><b lang="en">{field} · {len(v)}/{limit}</b><br>{escape(v)}</div>'
 page+='</section>'
Path('index.html').write_text(page+'</div></main></html>')
