"""Read a saved joint field lap; archive immutable raw evidence and a portable CSV.
    python -I tools/guard.py tools/nav/fieldlap.py [path to WowCompanion_Preferences.lua] [--out directory]
Reports sampled HUD availability and disagreement, not passability or a parity verdict.
"""
from pathlib import Path
import argparse, csv, hashlib, math, re, statistics, sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
import game
from saves import lua_table

FIELDS="seconds leg continent north west height facing speed companion_state companion_angle polestar_state polestar_angle max_frame_seconds".split()

def report(data):
    if data.get("schema") != 1:
        raise ValueError("not a schema-1 field trace")
    rows=[line.split("|") for line in data["rows"]]
    if any(len(r)!=len(FIELDS) for r in rows):
        raise ValueError("incomplete sample")
    events=[line.split("|",2) for line in data["events"]]
    out=[f'{data["result"]}; {len(rows)} common-pose samples. Frame gaps include both add-ons and the client.']
    for i in range(1,5):
        leg=[r for r in rows if int(r[1])==i]
        starts=[float(t) for t,k,s in events if int(k)==i and s.startswith("aim ")]
        if not starts:
            continue
        finish=[float(t) for t,k,s in events if int(k)==i and s.startswith("confirmed beside ")]
        out.append(f'Leg {i} ({"Companion" if i<=2 else "Polestar"} lead), '+(f'confirmed at {finish[0]-starts[0]:.2f}s' if finish else 'not confirmed'))
        if not leg:
            out.append("  no paired observations"); continue
        for label,j,usable in (("Companion",9,"route"),("Polestar",11,"travel")):
            seen=[float(r[0])-starts[0] for r in leg if r[j]!="-" and r[j-1]==usable]
            states={s:sum(r[j-1]==s for r in leg) for s in sorted(set(r[j-1] for r in leg))}
            out.append(f'  {label}: first routed needle '+(f'{seen[0]:.2f}s' if seen else 'not observed')+
                       f'; no visible needle {sum(r[j]=="-" for r in leg)}/{len(leg)} samples; states {states}')
        diffs=[abs(math.degrees(math.remainder(float(r[9])-float(r[11]),2*math.pi))) for r in leg if r[9]!="-" and r[11]!="-" and r[8]=="route" and r[10]=="travel"]
        out.append((f'  Paired routed angles: n={len(diffs)}, median {statistics.median(diffs):.1f} deg, max {max(diffs):.1f} deg' if diffs else '  No paired routed angles')+
                   f'; worst observed frame {1000*max(float(r[-1]) for r in leg):.1f} ms.')
    return rows,out

# Client terrain at the pose, not the coarser navigation sample or the player's body height.
def terrain_gradient(n,w,quads):
    size=1600/3
    cell=size/128
    u,v=(n%size)/cell,(w%size)/cell
    i,j=min(int(u),127),min(int(v),127)
    a,b=u-i,v-j
    outer,inner,there,_=quads
    if not there[i,j]: return None
    z0,zn,zw,z11,mid=map(float,(outer[i,j],outer[i+1,j],outer[i,j+1],outer[i+1,j+1],inner[i,j]))
    if b<=min(a,1-a): g,h=zn-z0,2*mid-z0-zn
    elif a<=min(b,1-b): g,h=2*mid-z0-zw,zw-z0
    elif a>=max(b,1-b): g,h=zn+z11-2*mid,z11-zn
    else: g,h=z11-zw,zw+z11-2*mid
    return g/cell,h/cell

SLOPE_FIELDS=FIELDS[:5]+["raw_unit_z"]+FIELDS[6:]+["falling","swimming","mounted","flying","companion_floor_candidates","terrain_degrees","grade_along_motion_degrees"]
def slope_report(data,gradient):
    if data.get("schema")!=2: raise ValueError("unrecognized slope trace")
    rows=[]; prev=None
    for line in data["rows"]:
        r=line.split("|")
        if len(r)!=len(SLOPE_FIELDS)-2: raise ValueError("incomplete slope sample")
        point=None if "-" in r[2:5] else tuple(map(float,r[2:5]))
        angle=grade=None
        if point and point[0]==1:
            g=gradient(*point[1:])
            if g is not None:
                angle=math.degrees(math.atan(math.hypot(*g)))
                if prev and prev[0]==r[1] and prev[1] and prev[1][0]==point[0]:
                    dn,dw=(point[i]-prev[1][i] for i in (1,2))
                    if dn or dw: grade=math.degrees(math.atan((dn*g[0]+dw*g[1])/math.hypot(dn,dw)))
        prev=r[1],point
        rows.append(r+[angle,grade])
    out=[f'{data["result"]}; {len(rows)} paired poses. Terrain beneath a pose is not measured body height.']
    ev=[e.split("|") for e in data["events"]]
    for i,name in ((1,"walk up"),(3,"walk down"),(5,"jump up"),(7,"walk across")):
        leg=[r for r in rows if r[1]==str(i)]
        if not leg: continue
        result=next((e[2] for e in ev if e[1]==str(i) and e[2] in ("at endpoint","player ended short")),"incomplete")
        out.append(f'{name}: {result}; falling flag present {sum(r[13]=="1" for r in leg)}/{len(leg)} samples; over 50 degrees underneath {sum(r[-2] is not None and r[-2]>50 for r in leg)}. Inspect the trajectory; an endpoint or a short attempt is not a passability verdict.')
    return rows,out

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('save',nargs='?',type=Path)
    parser.add_argument('--out',type=Path,default=Path(game.HOME)/'fieldlaps')
    parser.add_argument('--slope',action='store_true',help='latest slope trial, with actual client terrain (developer Python)')
    args=parser.parse_args()
    saves=[args.save] if args.save else list(Path(game.need()).glob('WTF/Account/*/*/*/SavedVariables/WowCompanion_Preferences.lua'))
    if not saves: sys.exit('No saved field lap yet. Reload or log out after the walk.')
    raw=max(saves,key=lambda p:p.stat().st_mtime).read_bytes()
    text=raw.decode('utf-8-sig', errors='replace')
    key='WCSlopeLog' if args.slope else 'WCLapLog'
    m=re.search('^'+key+r'\s*=\s*(?=\{)',text,re.M)
    if not m: sys.exit('No saved run in this file.')
    data=lua_table(text,m.end())
    fields=FIELDS
    if args.slope:
        sys.path.insert(0,str(Path(__file__).resolve().parent))
        import build
        data=data[-1]
        storage,_=build.setup(1)
        if storage.version.split('.')[-1]!=str(data['client']): sys.exit('Terrain build differs from the field run.')
        def gradient(n,w):
            size=1600/3
            tile=build.tile(1,31-math.floor(w/size),31-math.floor(n/size))
            return terrain_gradient(n,w,tile.quads) if tile else None
        rows,summary=slope_report(data,gradient)
        fields=SLOPE_FIELDS
    else: rows,summary=report(data)
    dest=args.out/(key+'-'+str(data['at'])+'-'+hashlib.sha256(raw).hexdigest()[:12])
    dest.mkdir(parents=True,exist_ok=True)
    (dest/'raw.lua').write_bytes(raw)
    with (dest/'poses.csv').open('w',newline='',encoding='utf-8') as f:
        w=csv.writer(f);w.writerow(fields);w.writerows(rows)
    (dest/'summary.txt').write_text('\n'.join(summary+list(data['events']))+'\n',encoding='utf-8')
    print(*summary,sep='\n');print('Evidence:',dest)
if __name__=='__main__': main()
