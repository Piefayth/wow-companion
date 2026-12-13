"""Plume: six movements above the shared Duet foot. Compare corners at native scale.
python -I tools/guard.py tools/art/chat_depth.py target/depth
"""
import sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, str(Path(__file__).resolve().parent))
import chat_inlays as art
from chat_inlays import curve, scroll, stone, W

ART = Path(__file__).resolve().parents[2]/'addon/WowCompanion/Art'
DEPTH, GAP, BAND = 672, 182, 46


def branch(a, root, points, radius, width, turns=1.2):
    lead = curve(*root,*points)
    a.line(scroll(lead,abs(radius),np.sign(radius)*turns),width,1.9)
    return lead


def leaf(a, root, *points, w=9):
    a.leaf(curve(*root,*points),w)


def rise(a):
    stem = branch(a,(0,0),(7,149,-3,267,29,312),-10,3.8)
    b = branch(a,stem[31],(26,188,94,112,121,159),21,4)
    u = branch(a,stem[41],(14,230,60,205,65,263),17,3.1)
    t = branch(a,b[37],(125,121,122,65,170,88),13,2.9)
    leaf(a,stem[67],15,314,5,340,0,378,w=8)
    leaf(a,stem[65],32,303,54,278,81,305,w=7)
    leaf(a,u[36],68,236,78,197,108,216)
    leaf(a,b[30],64,169,34,180,71,205,w=10)
    leaf(a,b[64],135,140,140,179,168,165)
    leaf(a,t[35],162,139,177,104,213,133,w=8)


def bow(a):
    stem = branch(a,(0,0),(7,149,-1,260,27,318),-11,3.8)
    b = branch(a,stem[26],(36,204,131,177,112,111),-23,4)
    u = branch(a,stem[42],(25,283,92,262,70,218),-16,3.1)
    t = branch(a,b[49],(135,151,137,79,177,93),12,2.8)
    leaf(a,stem[67],19,322,4,337,0,378,w=8)
    leaf(a,stem[61],30,306,51,269,90,301,w=7)
    leaf(a,u[43],80,255,83,222,118,220)
    leaf(a,b[37],88,183,108,157,145,196,w=10)
    leaf(a,b[21],45,166,25,185,52,200,w=7)
    leaf(a,t[30],154,143,170,112,217,133,w=8)


def ripple(a):
    stem = branch(a,(0,0),(27,109,-19,274,30,320),-11,3.8)
    b = branch(a,stem[38],(44,210,125,136,106,106),-22,4)
    u = branch(a,stem[48],(35,203,85,226,61,262),17,3.1)
    t = branch(a,b[38],(129,160,144,78,175,101),13,2.8)
    leaf(a,stem[68],18,319,5,354,0,378,w=8)
    leaf(a,stem[65],26,307,66,265,85,308,w=7)
    leaf(a,u[38],75,225,67,186,108,199)
    leaf(a,b[36],93,177,91,142,146,180,w=10)
    leaf(a,b[19],33,190,40,198,61,207,w=7)
    leaf(a,t[49],155,124,192,145,217,119,w=8)


def openwork(a):
    stem = branch(a,(0,0),(8,173,-1,257,33,310),-11,3.8)
    b = branch(a,stem[27],(58,191,118,103,166,123),17,4)
    u = branch(a,stem[37],(31,253,83,205,79,248),18,3.1)
    t = branch(a,b[29],(96,135,142,90,113,83),-14,2.8)
    leaf(a,stem[68],14,316,8,344,0,378,w=8)
    leaf(a,stem[62],45,284,48,267,78,297,w=7)
    leaf(a,u[54],99,227,90,199,129,207)
    leaf(a,b[29],77,164,55,185,89,185,w=10)
    leaf(a,b[45],127,136,122,175,169,169)
    leaf(a,b[62],168,122,175,87,219,103,w=8)


def returnwing(a):
    stem = branch(a,(0,0),(9,129,-6,255,35,315),-11,3.8)
    b = branch(a,stem[39],(31,143,120,185,115,109),-22,4)
    u = branch(a,stem[53],(23,209,78,207,62,255),16,3.1)
    t = branch(a,b[46],(137,163,146,86,180,111),13,2.8)
    leaf(a,stem[68],24,326,2,351,0,378,w=8)
    leaf(a,stem[60],43,291,71,263,89,308,w=7)
    leaf(a,u[46],80,221,83,177,114,194)
    leaf(a,b[31],48,171,66,194,35,205,w=10)
    leaf(a,b[45],102,164,133,148,149,181)
    leaf(a,t[38],160,128,171,163,205,142,w=8)


def quiet(a):
    stem = branch(a,(0,0),(5,160,-1,265,28,307),-11,3.8)
    b = branch(a,stem[29],(41,185,116,164,112,112),-23,4)
    u = branch(a,stem[42],(31,229,69,204,66,254),17,3.1)
    leaf(a,stem[68],14,320,4,345,0,378,w=8)
    leaf(a,stem[64],24,292,54,274,85,300,w=7)
    leaf(a,u[44],68,228,77,190,104,204)
    leaf(a,b[32],68,164,70,183,110,186,w=10)
    leaf(a,b[51],137,146,137,80,186,85,w=10)
    leaf(a,b[58],157,138,168,99,213,124,w=8)


class Motif(art.Inlay):
    def fit(self,p):
        if self.centre:
            return (p-[480,0])*.60+[480,0]
        return p*[.71,1]

    def line(self,p,width=2,tip=None):
        super().line(self.fit(p),width,tip)

    def leaf(self,p,w=9):
        super().leaf(self.fit(p),w*.8)


def duet(design,foot):
    sides = art.Inlay()
    design(sides)
    sides.both()
    sides.lay(.67,(1,1.03,1.07))
    sides.canvas.alpha_composite(foot)
    return sides


def base():
    foot = Motif()
    foot.centre = False
    art.briar(foot)
    foot.centre = True
    art.anthem(foot)
    return foot.canvas


def draw(a, gap):
    band = BAND if gap < DEPTH else 0
    slate = np.tile(stone(23,(17,18,20),calm=.45),(3,4,1))[-gap:,:W] * .72
    slate *= (1-.56*np.exp(-np.arange(gap-1,-1,-1)/5))[:,None,None]
    pic = Image.new('RGBA',(W,gap+band))
    pic.paste(Image.fromarray(slate.astype(np.uint8)),(0,band))
    pic.alpha_composite(a.canvas,(0,band+gap-art.H))
    pen = ImageDraw.Draw(pic)
    for i,c in enumerate([(34,27,22),(111,89,67),(61,46,31)]):
        pen.line((0,pic.height-3+i,W,pic.height-3+i),fill=c)
    if band:
        shade = Image.new('RGBA',(W,gap),(0,0,0,0))
        shade.putalpha(Image.fromarray(np.broadcast_to(210*np.exp(-np.arange(gap)[:,None]/17),(gap,W)).astype(np.uint8)))
        pic.alpha_composite(shade,(0,band))
        pic.paste(Image.fromarray(np.tile(stone(7,(22,23,26),calm=.45),(1,4,1))[:band,:W]))
        pen.text((17,9),'That gives us a place to start.',(216,208,192),
                 font=ImageFont.truetype('C:/Windows/Fonts/arial.ttf',19))
        def vine(part,w):
            return Image.open(ART/('Vine-'+part+'-9.tga')).convert('RGBA').resize((w,16),Image.Resampling.LANCZOS)
        pic.alpha_composite(vine('Left',32),(0,band-8))
        mid = vine('Mid',64)
        for x in range(32,W,64):
            pic.alpha_composite(mid,(x,band-8))
    return pic


if __name__ == '__main__':
    dest = Path(sys.argv[1])
    dest.mkdir(parents=True,exist_ok=True)
    art.SS, art.H = 3, 424
    foot = base()
    sheet = Image.new('RGBA',(W,art.H))
    label = ImageFont.truetype('C:/Windows/Fonts/arial.ttf',22)
    for i,design in enumerate((rise,bow,ripple,openwork,returnwing,quiet)):
        a = duet(design,foot)
        assert not a.paths and a.canvas.getbbox()[1] > 0
        full = draw(a,DEPTH)
        full.save(dest/f'{design.__name__}.png')
        draw(a,GAP).save(dest/f'{design.__name__}_short.png')
        corner = full.crop((0,DEPTH-art.H,W//3,DEPTH))
        pen = ImageDraw.Draw(corner)
        pen.line((0,0,0,art.H),fill=(94,73,52))
        pen.text((W//3-24,28),str(i+1),fill=(185,157,126),font=label,anchor='ra')
        sheet.paste(corner,(i%3*(W//3),0))
        if i%3 == 2:
            sheet.save(dest/f'branches{i//3+1}.png')
