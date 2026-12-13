"""Quiet, the bronze inlay at the foot of an unfinished Chat page.
python -I tools/guard.py tools/art/make_chat_inlay.py
Coordinates run along and up from the footer. Transcript.lua crops the top
as messages cover the slate. Bump the filename there and here together.
"""
import sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage as nd

sys.path.insert(0, str(Path(__file__).resolve().parent))
from make_scrollbar_art import bez, ribbon, curl, BARK, write_tga
import artout

W, H, SS = 960, 424, 3


def curve(*coords):
    return bez(*np.reshape(coords, (4, 2)), n=80)


def join(*paths):
    return np.concatenate([paths[0]] + [p[1:] for p in paths[1:]])


def scroll(lead, r, turns):
    return join(lead, curl(lead[-1], lead[-1] - lead[-3], r, turns, .25, 160))


class Inlay:
    def __init__(self):
        self.canvas = Image.new('RGBA', (W, H))
        self.paths = []

    def shape(self, p):
        self.paths.append(np.array(p))

    def line(self, p, width=2, tip=None):
        if tip is not None:
            width = np.linspace(width, tip, len(p))
        self.shape(ribbon(p, width / 2))

    def leaf(self, p, w=9):
        t = np.linspace(0, np.pi, len(p))
        self.shape(ribbon(p, w * np.sin(t)**1.3 / 2))

    def both(self):
        self.paths += [p * [-1, 1] + [W, 0] for p in self.paths]

    def lay(self, opacity, tone=(1, 1, 1)):
        """Relief lit from the top left. Do the light after mirroring the wire."""
        m = Image.new('L', (W*SS, H*SS))
        d = ImageDraw.Draw(m)
        for p in self.paths:
            d.polygon([tuple(q) for q in (p * [1, -1] + [0, H]) * SS], fill=255)
        self.paths.clear()
        mask = np.asarray(m, dtype=np.float32)/255
        relief = nd.gaussian_filter(mask, SS * .5)
        y, x = np.gradient(relief)
        light = np.clip(relief * .47 + SS * (.54*x + .81*y), 0, 1)
        edge = nd.gaussian_filter(mask, SS * .18)
        shadow = nd.shift(nd.gaussian_filter(mask, SS * .8), (SS*.9, SS*.58), order=1)
        layer = Image.new('RGBA', m.size)
        layer.putalpha(Image.fromarray((shadow * 215).astype(np.uint8)))
        metal = np.zeros((*mask.shape, 4), np.uint8)
        for i, factor in enumerate(tone):
            metal[..., i] = np.interp(light, [0, .45, 1], [v[i] * factor for v in BARK])
        metal[..., 3] = (edge*opacity*255).astype(np.uint8)
        layer.alpha_composite(Image.fromarray(metal))
        self.canvas.alpha_composite(layer.resize((W,H), Image.Resampling.LANCZOS))


def briar(a):
    br = curve(-6,-5, 27,34, 94,8, 133,41)
    high = curve(-2,0, 37,27, 0,78, 30,110)
    low = curve(0,0, 63,7, 123,4, 193,15)
    sprig = curve(*br[21],61,36,38,69,65,87)
    tip = curve(*high[32],25,81,8,110,18,132)
    foot = curve(*low[44],174,3,263,29,326,18)
    for lead,r,t,w in [(br,28,1.3,4.1),(high,19,-1.28,3.5),(low,15,1.14,3),
                       (sprig,12,-1.15,2.4),(tip,8,-1.09,2.2)]:
        a.line(scroll(lead,r,t),w,1.75)
    a.line(foot,2.6,1.6)
    a.both()
    a.lay(.73)
    for c,w in [((*br[30],64,45,71,63,93,65),9),
                ((*br[41],85,37,88,48,113,49),7),
                ((*low[62],165,17,151,45,176,52),10),
                ((*foot[39],239,22,235,39,261,43),8),
                ((*foot[49],266,16,276,4,303,9),6),
                ((*foot[65],314,28,328,12,355,22),7),
                ((*high[51],3,101,11,117,3,135),6),
                ((*high[72],41,135,30,141,57,155),7)]:
        a.leaf(curve(*c),w)
    a.both()
    a.lay(.67,(1,1.07,1.22))


def anthem(a):
    outer = curve(479,-2,456,79,327,0,256,48)
    inner = curve(479,0,429,52,322,46,359,94)
    tail = curve(*outer[44],287,24,231,4,164,19)
    a.line(scroll(outer,25,-1.28),4,1.7)
    a.line(scroll(inner,20,-1.17),3.5,1.8)
    a.line(scroll(curve(*outer[28],398,58,453,99,430,123),15,1.16),3,1.8)
    a.line(scroll(tail,10,-1.05),2.7,1.75)
    a.both()
    a.lay(.72)
    for c,w in [((478,0,476,47,437,57,460,97),11),((*inner[26],401,64,416,88,388,111),9),
                ((*outer[54],318,44,330,63,301,78),8),((*tail[54],171,12,147,0,100,20),7)]:
        a.leaf(curve(*c),w)
    a.both()
    a.leaf(curve(480,-2,480,53,480,95,480,145),15)
    a.lay(.63,(1,1.08,1.14))


def branch(a, root, points, radius, width):
    lead = curve(*root,*points)
    a.line(scroll(lead,abs(radius),np.sign(radius)*1.2),width,1.9)
    return lead


def leaf(a, root, *points, w=9):
    a.leaf(curve(*root,*points),w)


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


class Motif(Inlay):
    def fit(self,p):
        if self.centre:
            return (p-[480,0])*.60+[480,0]
        return p*[.71,1]

    def line(self,p,width=2,tip=None):
        super().line(self.fit(p),width,tip)

    def leaf(self,p,w=9):
        super().leaf(self.fit(p),w*.8)


def main():
    sides = Inlay()
    quiet(sides)
    sides.both()
    sides.lay(.67,(1,1.03,1.07))
    foot = Motif()
    foot.centre = False
    briar(foot)
    foot.centre = True
    anthem(foot)
    sides.canvas.alpha_composite(foot.canvas)
    assert sides.canvas.getbbox()[1] > 0
    texture = Image.new('RGBA', (1024,512))
    texture.paste(sides.canvas)
    out = Path(__file__).resolve().parents[2]/'addon/WowCompanion_Agent/Art'
    artout.clear(out, 'Quiet-*.tga')
    write_tga(out/'Quiet-1.tga', np.asarray(texture))


if __name__ == '__main__':
    main()
