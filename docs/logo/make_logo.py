import subprocess,os
D=os.path.dirname(os.path.abspath(__file__)).replace('\\','/')+'/'
DARK,TOP,BACK,LOW,W1,W2='#07263D','#4DB2F0','#1E7CC2','#0F4C82','#FFC23C','#F0701E'
E='M60 20H212V48L192 68H84L76 76V180L84 188H192L212 208V236H60L28 204V52Z'
WAVE='M52 128H84A22 22 0 0 1 128 128A22 22 0 0 0 172 128H204'
def art(p=''): return f'''<defs><linearGradient id="{p}w" x1="52" y1="128" x2="232" y2="128" gradientUnits="userSpaceOnUse"><stop offset="0" stop-color="{W1}"/><stop offset="1" stop-color="{W2}"/></linearGradient></defs>
<path d="{E}" fill="none" stroke="{DARK}" stroke-width="16" stroke-linejoin="round"/>
<path d="{E}" fill="{BACK}"/>
<path d="M60 20H212V48L192 68H84L80 72L44 36Z" fill="{TOP}"/>
<path d="M60 236H212V208L192 188H84L80 184L44 220Z" fill="{LOW}"/>
<g fill="{DARK}" stroke="{DARK}" stroke-linecap="round" stroke-linejoin="round"><path d="{WAVE}" fill="none" stroke-width="32"/><circle cx="204" cy="128" r="36" stroke="none"/></g>
<g fill="none" stroke="url(#{p}w)" stroke-linecap="round" stroke-linejoin="round"><path d="{WAVE.replace('H204','H184')}" stroke-width="16"/><circle cx="204" cy="128" r="20" stroke-width="16"/></g>
'''
head=lambda w,h,v:f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" viewBox="{v}">\n'
T='<title>EECaS</title>\n'
open(D+'eecas.svg','w',newline='\n').write(head(256,256,'0 0 256 256')+T+art()+'</svg>\n')
open(D+'../../app/icons/app.svg','w',newline='\n').write(head(128,128,'0 0 256 256')+art()+'</svg>\n')
# with the name
open(D+'_n.svg','w',encoding='utf8').write(head(760,256,'0 0 760 256')+'<title>EECaS</title>\n'+art()+f'<text x="272" y="146" font-family="Inter,Segoe UI,Arial" font-weight="700" font-size="128" fill="{DARK}">EECaS</text><text x="278" y="196" font-family="Inter,Segoe UI,Arial" font-size="27" fill="#4A5560">Extensible Electrical CAD and Simulator</text></svg>')
subprocess.run([os.environ.get('INKSCAPE','inkscape'),D+'_n.svg','--export-text-to-path','--export-plain-svg','--export-filename='+D+'eecas_name.svg'],check=True,capture_output=True)
import os; os.remove(D+'_n.svg')
# with its dimensions: three times as large, all numbers in units of the 256 x 256 logo
K=3
o=[]
R='#B00020'
def t(x,y,s,a='middle',turn=0,size=6,color=R,w='normal'): o.append(f'<text x="{x}" y="{y}" text-anchor="{a}" font-size="{size}" font-weight="{w}" fill="{color}" stroke="none"'+(f' transform="rotate({turn} {x} {y})"' if turn else '')+f'>{s}</text>')
def line(*p): o.append(f'<path d="M{p[0]} {p[1]}L{p[2]} {p[3]}"/>')
def arrow(x,y,dx,dy): o.append(f'<path d="M{x} {y}L{x-4*dx-1.4*dy} {y-4*dy-1.4*dx}L{x-4*dx+1.4*dy} {y-4*dy+1.4*dx}Z" fill="{R}" stroke="none"/>')
def hor(a,b,y,frm,s=None):
    for x in (a,b): line(x,frm,x,y+(2 if y>frm else -2))
    s=s or f'{b-a:g}'
    line(a,y,b,y)
    if b-a>=12: arrow(a,y,-1,0); arrow(b,y,1,0)
    t((a+b)/2,y-2,s)
def ver(a,b,x,frm,s=None):
    for y in (a,b): line(frm,y,x+(2 if x>frm else -2),y)
    line(x,a,x,b)
    if b-a>=12: arrow(x,a,0,-1); arrow(x,b,0,1)
    t(x-2,(a+b)/2,s or f'{b-a:g}',turn=-90)
def lead(x,y,x2,y2,s,a='start'):
    line(x,y,x2,y2); line(x2,y2,x2+(6 if a=='start' else -6),y2); t(x2+(8 if a=='start' else -8),y2+2,s,a); o.append(f'<circle cx="{x}" cy="{y}" r="1.2" fill="{R}" stroke="none"/>')
# above
hor(60,212,-10,20); hor(28,76,-26,52); hor(76,192,-26,68); hor(28,212,-42,52); hor(0,256,-58,0)
# below: from the left edge
hor(0,28,264,204,'28'); hor(28,60,264,204); hor(60,84,264,236); hor(52,84,278,128); hor(84,128,278,128); hor(128,172,278,128); hor(172,204,278,128); hor(0,52,278,128,'52')
# left
ver(20,52,-10,60); ver(52,204,-10,28); ver(204,236,-10,28); ver(20,236,-26,60); ver(0,256,-42,0)
# right
ver(20,48,262,212); ver(48,68,262,212,'20'); ver(68,188,262,192); ver(188,208,262,192,'20'); ver(208,236,262,212); ver(0,128,278,204,'128')
lead(76,72,300,14,'inner corners cut: 8 × 8')
lead(120,40,300,30,'faces meet at 45°, from the middle of the outer cut to the inner one')
lead(216,34,300,46,'outline: line 16 wide, half of it outside, round corners')
lead(106,106,300,62,'wave: line 16 wide on an outline 32 wide, round ends')
lead(150,150,300,166,'two half circles, radius 22, to the middle of the line')
lead(224,128,300,94,'ring: circle ⌀ 40, line 16 wide')
lead(204,128,300,110,'its hole: ⌀ 24')
lead(238,140,300,126,'its outline: circle ⌀ 72')
y=186
t(300,y,'Colors','start',0,7,'#222','bold')
for name,c in (('Upper face',TOP),('Back',BACK),('Lower face',LOW),('Outline',DARK),('Wave, left end',W1),('Wave, right end',W2)):
    y+=11; o.append(f'<rect x="300" y="{y-7}" width="16" height="9" fill="{c}" stroke="#666" stroke-width=".4"/>'); t(322,y,f'{name}  {c}','start',0,6,'#222')
t(300,y+16,'All lengths are in units: the logo is 256 × 256.','start',0,6,'#222'); t(300,y+25,'Lines are measured from their middle.','start',0,6,'#222')
vb=(-60,-76,600,372)
grid=''.join(f'M{i} 0V256M0 {i}H256' for i in range(0,257,16))
open(D+'eecas_dimensions.svg','w',encoding='utf8',newline='\n').write(head(vb[2]*K,vb[3]*K,' '.join(map(str,vb)))+f'<title>EECaS logo with its dimensions</title>\n<rect x="{vb[0]}" y="{vb[1]}" width="{vb[2]}" height="{vb[3]}" fill="#fff"/>\n<path d="{grid}" stroke="#c9d3da" stroke-width=".3" fill="none"/>\n<g opacity=".85">\n{art()}</g>\n<g fill="none" stroke="{R}" stroke-width=".5" font-family="Segoe UI,Arial,sans-serif">\n'+'\n'.join(o)+'\n</g>\n</svg>\n')
# the picture while the program starts, and the icon of the program on Windows (Pillow: ImageMagick wrote damaged small sizes)
ink=os.environ.get('INKSCAPE','inkscape')
subprocess.run([ink,D+'eecas_name.svg','-w','720','--export-filename='+D+'../../app/icons/splash.png'],check=True,capture_output=True)
subprocess.run([ink,D+'eecas.svg','-w','256','--export-filename='+D+'_i.png'],check=True,capture_output=True)
from PIL import Image
Image.open(D+'_i.png').convert('RGBA').save(D+'../../app/icons/app.ico',sizes=[(n,n) for n in (256,128,64,48,32,16)],bitmap_format='bmp')
os.remove(D+'_i.png')
