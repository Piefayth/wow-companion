"""Duet: alternative silhouettes above one shared foot, covered by the last turn.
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


def plume(a):
    stem = curve(0,0, 7,149, -3,267, 29,312)
    lower = curve(*stem[35],25,169,111,158,109,117)
    upper = curve(*stem[46],18,226,58,213,57,264)
    brow = curve(*lower[42],110,147,131,72,166,85)
    a.line(scroll(stem,10,-1.14),3.8,1.9)
    a.line(scroll(lower,23,-1.28),4,2)
    a.line(scroll(upper,17,1.18),3.1,1.9)
    a.line(scroll(brow,12,1.09),2.8,1.85)
    a.leaf(curve(*lower[26],56,175,82,163,109,200),11)
    a.leaf(curve(*lower[49],108,151,122,118,159,144),9)
    a.leaf(curve(*upper[38],51,237,74,218,74,187),9)
    a.leaf(curve(*stem[65],32,303,54,278,81,305),7)
    a.leaf(curve(*stem[67],15,314,5,340,0,378),8)
    a.leaf(curve(*brow[44],144,99,160,124,207,104),8)


def sweep(a):
    spine = curve(0,264, 38,99,175,200,177,91)
    tail = curve(*spine[22],58,189,25,114,65,115)
    spur = curve(*spine[39],143,145,88,91,125,80)
    reed = curve(0,0, -2,138, 15,157, 0,340)
    a.line(scroll(spine,19,-1.16),3.9,2)
    a.line(scroll(tail,15,1.18),3,1.9)
    a.line(scroll(spur,12,1.16),3,1.9)
    a.line(reed,3,2)
    a.leaf(curve(*spine[16],33,225,17,265,41,285),9)
    a.leaf(curve(*spine[23],54,184,29,239,74,248),9)
    a.leaf(curve(*spine[34],87,164,97,205,129,199),10)
    a.leaf(curve(*spine[49],155,185,161,150,202,157),9)
    a.leaf(curve(*spine[71],176,90,201,109,225,72),9)
    a.leaf(curve(*reed[66],25,295,7,316,0,375),7)


def trail(a,side):
    reach = curve(0,0, -13,203,81,146,122,141)
    bough = curve(*reach[24],19,208,93,166,69,224)
    a.line(scroll(reach,26,-1.25),4,2)
    a.line(scroll(bough,18,1.22),3.5,1.9)
    a.leaf(curve(*reach[52],72,168,83,188,113,186),10)
    a.leaf(curve(*reach[75],163,140,140,75,196,79),11)
    a.leaf(curve(*reach[66],163,164,175,102,221,124),8)
    if side:
        tip = curve(*bough[21],21,228,0,244,0,315)
        a.line(tip,3,2)
        a.leaf(curve(*tip[44],12,253,34,251,48,292),8)
        a.leaf(curve(*bough[54],80,194,94,231,125,238),7)
    else:
        tip = curve(*bough[18],0,229,14,303,34,321)
        a.line(scroll(tip,12,-1.1),3,1.85)
        a.leaf(curve(*tip[37],17,266,83,250,64,283),9)
        a.leaf(curve(*tip[50],8,312,5,359,0,408),8)
        a.leaf(curve(*tip[73],31,346,10,325,23,362),7)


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
    if design is trail:
        design(sides,True)
        sides.paths = [p * [-1,1]+[W,0] for p in sides.paths]
        design(sides,False)
    else:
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
    for design in (plume,sweep,trail):
        a = duet(design,foot)
        assert not a.paths and a.canvas.getbbox()[1] > 0
        for gap in (DEPTH,GAP):
            draw(a,gap).save(dest/f'{design.__name__}{gap}.png')
