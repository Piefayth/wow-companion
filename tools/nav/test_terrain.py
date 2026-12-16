"""Run with python -I tools/guard.py tools/nav/test_terrain.py from the repo root."""
import hashlib
from pathlib import Path
import sys
from types import SimpleNamespace

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent)]
import numpy as np
import bake
import casc
import harness_arrow


def variants():
    s = casc.Storage.__new__(casc.Storage)
    x, y = [hashlib.md5(v).digest() for v in (b"a", b"b")]
    s.fdids = np.array([7, 7, 7])
    for keys in [(x, y, y), (y, y, x)]:
        s.fckeys = np.frombuffer(b"".join(keys), "V16")
        for data in [{}, {x: b"a"}, {y: b"b"}, {x: b"a", y: b"b"}, {x: b"corrupt"}]:
            s.by_ckey = data.get
            assert s.read(6) is None and s.read(8) is None
            try:
                content = s.require(7)
            except FileNotFoundError:
                assert not data
            except ValueError:
                assert len(data) > 1 or data.get(x) == b"corrupt"
            else:
                assert len(data) == 1 and content in (b"a", b"b") and content in data.values()
    assert bake.settings(SimpleNamespace(input_key=x)) != bake.settings(SimpleNamespace(input_key=y))


def footing():
    lua, _ = harness_arrow.shipped_mesh()
    lua.execute("""
        local T,keep=WC.Travel,{}
        for _,p in ipairs({{-6827.1,758.5,44,46.891}, {-6822.8,742.7,42.54,45.598}}) do
            local x,y=p[1],p[2]
            while not T.Load(1,x,y,keep) do end
            local at=T.Locate(1,x,y,p[3])
            assert(at and not at.off and at.a==2846 and at.p==532)
            for _,z in ipairs({32,56,p[4]}) do
                local other,why=T.Locate(1,x,y,z)
                assert(not other and why=="nowhere", "a rejected height was projected back onto the mesh")
            end
        end
    """)


def services():
    lua, _ = harness_arrow.shipped_mesh()
    lua.execute("""
        local T,keep=WC.Travel,{}
        -- Harvest mailInfo interactions 471192, 512228, 427428 and the first
        -- breadcrumb of auctioneer-408801 on the same plaza.
        for _,s in ipairs({
            {-6840.8002929688,736.20001220703,42.4,.04,517},
            {-6837.7001953125,735,42,.07,532},
            {1660.3000488281,-4430.5,17.2,.07,1833},
            {1660.2710177071694,-4430.810736350582,17.13717343974,.078218619698047,1833},
        }) do
            local x,y,z,ze,p=unpack(s)
            while not T.Load(1,x,y,keep) do end
            local at,why=T.Locate(1,x,y,z,nil,ze)
            assert(at and not at.off and at.p==p, tostring(why or at and at.p))
            local fix={c=1,x=x,y=y,z=z,ze=ze}
            local j=T.Plan(fix,{c=1,x=x,y=y,surfaces={fix}},nil,{run=7,swim=4.72},{})
            while not j.Step(function() return true end) do end
            assert(j.legs and T.Arrived(j.legs,at),j.reason)
        end
        local at,why=T.Locate(1,1660.3000488281,-4430.5)
        assert(not at and why=="floors")
    """)


def layers():
    """Stormwind's cathedral square, at heights of its polygons' own vertices (round4/search.py found each place)."""
    lua, _ = harness_arrow.shipped_mesh()
    lua.execute("""
        local T,keep=WC.Travel,{}
        local function at(x,y,z)
            while not T.Load(0,x,y,keep) do end
            return T.Locate(0,x,y,z,nil,.1)
        end
        -- Terrain is mapped here, so a measured interval inside one polygon's
        -- vertex range binds nothing: that rule is for where the bake omits ground.
        local p,why=at(-8786.7621527777792,459.50520833333337,78.75)
        assert(not p and why=="nowhere",tostring(why or p.p))
        -- The terrain of 3627's layer is not at this height; its every
        -- triangulation still holds it.
        p=at(-8831.3368055555566,486.50173611111109,113)
        assert(p and not p.off and p.p==3627,tostring(p and p.p))
    """)


def closures():
    lua, _ = harness_arrow.shipped_mesh()
    lua.execute("""
        local T,cache=WC.Travel,{}
        local function node(i)
            local p=T.Data.nodes[i]
            return {x=p.x,y=p.y,z=p.z,c=p.c,node=i,id="n"..i}
        end
        local function attempt(i,j)
            local s=T.WalkFrom(node(i),{run=14,swim=4.72},cache)
            local job=s.To(node(j))
            local checks=0
            repeat
                local done=job.Step(function() checks=checks+1 return checks%100~=0 end)
            until done
            s.Close()
            return job,checks
        end
        local first,n=attempt(42,22)
        assert(first.reason=="no way")
        local d=T.Maps[1]
        local previous=assert(cache[d])
        local second,m=attempt(42,22)
        assert(second.reason=="no way" and m<n and cache[d]==previous)
        -- A previous no-way proof cannot rule out a walk on the upper level.
        assert(attempt(22,22).seconds==0)
        d.dataset="another bake"
        local third,k=attempt(42,22)
        assert(third.reason=="no way" and k>m and cache[d]~=previous)
    """)


def gap(stop):
    lua, _ = harness_arrow.shipped_mesh()
    lua.execute("""
        local stop=...
        local T,p=WC.Travel,Player
        p.cont,p.north,p.west,p.speed,p.run=1,1707.59,-4295.71,7,7
        Maps[3000]={name="Aim",cont=1,north0=330,west0=-4700}
        ARROW_FRAME.IsVisible=ARROW_FRAME.IsShown
        ARROW_FRAME.GetEffectiveAlpha=function(self) return self.alpha end
        local keep,locate,plans={},T.Locate,0
        while not T.Load(1,p.north,p.west,keep) do end
        local exact=assert(locate(1,p.north,p.west,30.9))
        assert(exact.p==3615)
        T.Locate=function() return nil,"nowhere" end
        T.Plan=function(src)
            plans=plans+1
            if p.speed>0 then assert(src.p==3615) end
            return {Step=function() return true end,reason=T.NO_FOOTING}
        end
        local function tick()
            Clock=Clock+20
            ARROW_FRAME:OnUpdate(.02)
            RunJobs()
            return WC.Arrow.Display()
        end
        local function off()
            for _,w in ipairs(Made) do
                if rawget(w,"text")=="Off mapped ground" then return true end
            end
        end
        PROVIDED.aim(3000,0,0,"test")
        for i=1,124 do tick() end
        assert(not off() and plans==0)
        for i=1,60 do tick() end
        assert(off() and plans==0 and not WC.Arrow.At())
        if stop then
            p.speed=0
            local a=tick()
            assert(a.none==T.NO_FOOTING and not off())
        else
            T.Locate=function() return exact end
            tick()
            assert(not off() and plans==1)
        end
    """, stop)


if __name__ == "__main__":
    variants()
    footing()
    services()
    layers()
    closures()
    gap(True)
    gap(False)
    print("variants, input identity, Hold starts, service contacts, wrong heights, measured layers, closures and gaps: OK")
