"""Full-height Chat trials. The last turn masks the very same drawing.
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


def climbing(a):
    stem = curve(0,0, 1,117, -7,171, 67,210)
    shoot = curve(*stem[51],37,219,14,241,39,267)
    reed = curve(*stem[32],9,184,4,238,15,302)
    a.line(scroll(stem,28,-1.28),4.2,2)
    a.line(scroll(shoot,16,-1.19),3.1,1.9)
    a.line(reed,2.9,1.85)
    a.both()
    a.lay(.66)
    for c,w in [((*stem[56],45,177,46,154,83,152),10),
                ((*stem[69],76,228,65,249,95,261),9),
                ((*reed[54],14,291,44,296,49,328),8),
                ((*reed[63],1,286,5,302,2,320),6),
                ((*shoot[37],51,238,45,225,71,231),7)]:
        a.leaf(curve(*c),w)
    a.both()
    a.lay(.65,(1,1.07,1.22))
    art.briar(a)


def crown(a):
    plume = curve(480,0, 474,138,337,158,389,223)
    split = curve(*plume[41],402,177,474,199,426,265)
    wing = curve(*plume[35],372,154,263,104,253,168)
    a.line(scroll(plume,31,-1.26),4.4,1.95)
    a.line(scroll(split,15,1.13),3,1.8)
    a.line(scroll(wing,21,-1.15),3.5,1.8)
    a.both()
    a.lay(.65)
    for c,w in [((*wing[33],328,154,354,187,321,214),12),
                ((*wing[51],286,142,304,156,290,173),8),
                ((*wing[69],224,133,205,177,173,154),9),
                ((*split[48],454,226,470,256,448,286),9),
                ((*plume[64],350,235,385,265,347,291),10),
                ((480,134,478,192,458,159,463,223),9)]:
        a.leaf(curve(*c),w)
    a.both()
    a.leaf(curve(480,136,480,199,480,261,480,315),14)
    a.lay(.62,(1,1.07,1.22))
    art.anthem(a)


class Motif(art.Inlay):
    def fit(self,p):
        if self.centre:
            return (p-[480,0])*.60+[480,0]
        return p*[.71,1]

    def line(self,p,width=2,tip=None):
        super().line(self.fit(p),width,tip)

    def leaf(self,p,w=9):
        super().leaf(self.fit(p),w*.8)


def duet(a):
    a.centre = False
    climbing(a)
    a.centre = True
    art.anthem(a)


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
    art.SS, art.H = 3, 344
    for design in (climbing,crown,duet):
        a = Motif() if design is duet else art.Inlay()
        design(a)
        assert not a.paths and a.canvas.getbbox()[1] > 0
        for gap in (DEPTH,GAP):
            draw(a,gap).save(dest/f'{design.__name__}{gap}.png')
