"""Chat well trials. Draw in coordinates measured along the foot and up from it.
python -I tools/guard.py tools/art/chat_inlays.py <scratch directory>
Each drawing is a transparent inlay. The sample adds the chat floor and foot
rule so it can be compared in the transcript without changing the window.
"""
import sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage as nd

sys.path.insert(0, str(Path(__file__).resolve().parent))
from make_scrollbar_art import bez, ribbon, curl, BARK
from make_slate import stone

W, H, SS = 960, 180, 4


def curve(*coords):
    return bez(*np.reshape(coords, (4, 2)), n=80)


def join(*paths):
    return np.concatenate([paths[0]] + [p[1:] for p in paths[1:]])


def arc(x, y, radius, a, b):
    angle = np.deg2rad(np.linspace(a, b, 180))
    return np.stack((x + radius * np.cos(angle), y + radius * np.sin(angle)), 1)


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


def tracery(a):
    # Spokes share their knots with the scallops that span them.
    tips = np.array([(0,150),(35,96),(86,55),(159,24),(273,0)])
    for tip in tips[1:-1]:
        a.line([[0,0],tip],2.6)
    a.both()
    a.lay(.54)
    for size in (1,.88,.58,.29):
        for u,v in zip(tips[:-1],tips[1:]):
            mid=(u+v)*.416
            a.line(curve(*(u*size), *((mid*.66+u*.34)*size),
                         *((mid*.66+v*.34)*size), *(v*size)), 2.1)
    a.both()
    a.lay(.59,(.93,1.1,1.35))
    a.line(scroll(curve(0,0,43,4,69,6,83,25),9,1.27),3.2,1.8)
    a.line(scroll(curve(0,0,14,13,11,40,27,52),8,-1.23),2.7,1.6)
    a.both()
    a.lay(.83)


def horizon(a):
    rng = np.random.default_rng(9)
    for k, points in enumerate([
        [99,67,112,75,93,54,70,66,101,63,75,41,52,78,73,108,86],
        [80,95,64,57,34,45,39,25,28,54,50,40,30,38,53,58,67],
        [56,34,38,23,15,8,10,4,5,12,18,26,16,24,29,53,50]]):
        x = np.arange(W+1)
        y = np.interp(x, np.linspace(0,W,len(points)),points)
        for n,size in [(75,6),(213,3),(531,1.4)]:
            y += np.interp(x,np.linspace(0,W,n),rng.uniform(-size,size,n))
        a.shape([(0,0),*zip(x,y),(W,0)])
        if k:
            for pos in rng.integers(0,W,137 if k==1 else 69):
                h = (12+27*(abs(pos-W/2)/(W/2))**2)*rng.uniform(.45,1.6)*k
                base = y[pos]-2
                for t in np.arange(.16,1,.098):
                    r = .22*h*(1-t)*rng.uniform(.78,1.15)
                    a.shape([(pos-r,base+t*h-.08*h),(pos,base+min(1,t+.22)*h),(pos+r,base+t*h-.08*h),(pos,base+t*h)])
                a.line([(pos,base-3),(pos,base+h)],max(h/24,1),1)
        a.lay([.49,.74,.96][k],[(.79,1.05,1.66),(.40,.70,1.16),(.21,.36,.65)][k])


def orrery(a):
    x,y=480,-120
    for r in (164,189,202,246):
        a.line(arc(x,y,r,20,160),2)
    for j in range(-10,11):
        t=np.deg2rad(90+j*4.5)
        a.line([[x+r*np.cos(t),y+r*np.sin(t)] for r in (189,202 if j%4==0 else 195)],1.7)
    a.lay(.61,(.9,1.06,1.23))
    for deg in (45,67.5,90,112.5,135):
        for sign in (1,-1):
            coords = np.array([[153,0],[193,sign*11],[246,0],[193,sign*3],[153,0]])
            t=np.deg2rad(deg)
            a.shape(coords @ [[np.cos(t),np.sin(t)],[-np.sin(t),np.cos(t)]] + [x,y])
    a.lay(.78)
    a.line(scroll(curve(358,-1,289,84,202,5,147,45),19,-1.22),3.5,1.75)
    a.line(scroll(curve(277,1,166,36,109,3,56,21),11,-1.18),2.6,1.65)
    a.both()
    a.lay(.59)


def current(a):
    for i in range(4):
        k=i*8
        a.line(join(curve(-4,95-k,105,101-k,137,13-k*.5,288,33-k),
                    curve(288,33-k,421,55-k,476,77-k,598,45-k),
                    curve(598,45-k,793,-10-k,826,100-k,965,72-k)),2.3,1.65)
    a.lay(.38,(.85,1.14,1.6))
    l = curve(-5,0,67,77,182,69,224,117)
    r = curve(962,0,920,68,773,44,735,93)
    a.line(scroll(l,23,1.22),4.1,1.75)
    a.line(scroll(curve(*l[23],129,66,227,36,278,74),16,1.12),3,1.65)
    a.line(scroll(r,20,-1.25),3.7,1.75)
    a.line(scroll(curve(*r[24],809,72,736,23,695,54),13,-1.14),2.8,1.65)
    a.lay(.76)
    for c in [(*l[10],81,70,35,109,64,129),(*l[19],95,68,76,86,109,109),
              (*l[30],126,62,138,95,161,108),(*l[49],213,94,209,64,246,75),
              (*r[9],914,46,938,89,897,123),(*r[24],863,59,897,80,854,99),
              (*r[35],823,55,818,81,788,96),(*r[60],734,67,740,98,704,110)]:
        a.leaf(curve(*c),9)
    a.lay(.72)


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


def sample(inlay):
    floor = np.tile(stone(23,(17,18,20),calm=.45),(1,4,1))[:H,:W] * .72
    floor *= (1-.56*np.exp(-np.arange(H-1,-1,-1)/5))[:,None,None]
    pic = Image.fromarray(floor.astype(np.uint8)).convert('RGBA')
    pic.alpha_composite(inlay)
    d = ImageDraw.Draw(pic)
    for i,c in enumerate([(34,27,22),(111,89,67),(61,46,31)]):
        d.line((0,H-3+i,W,H-3+i),fill=c)
    return pic


if __name__ == '__main__':
    dest = Path(sys.argv[1])
    dest.mkdir(parents=True,exist_ok=True)
    for draw in (briar,tracery,horizon,orrery,current,anthem):
        a = Inlay()
        draw(a)
        assert not a.paths and a.canvas.getbbox()[1] > 0
        a.canvas.save(dest/(draw.__name__+'-inlay.png'))
        sample(a.canvas).save(dest/(draw.__name__+'.png'))
