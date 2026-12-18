local function whole(x,p) assert(math.abs(x/p-math.floor(x/p+.5)) < 1e-6,x) end
for _,p in ipairs({1,.7111/.6,768/1440/.64,768/2160/.5,.5}) do
    for set,widths in ipairs({{40,80,100,70,70},{40,80,100,70,70,160},{40,80,100}}) do
        for _,size in ipairs(SIZES) do
            local w=size[1]
            local t=tabLay(w,widths,p)
            local total=t.gap*(#widths-1)
            for _,x in ipairs({t.x,t.gap,t.half,t.plaque}) do whole(x,p) end
            for i,j in ipairs(t.joins) do
                whole(j[1],p); whole(j[2],p)
                assert(j[2]>0)
                if i>1 then local a=t.joins[i-1]; assert(math.abs(a[1]+a[2]-j[1])<=1e-9) end
            end
            assert(math.abs(t.plaque-t.tabs[1].w-t.gap)<=1e-9)
            for i,width in ipairs(widths) do
                local o=t.tabs[i]
                whole(o.w,p)
                total=total+o.w
                assert(width*o.scale<=o.w-2*TAB_PAD+1e-9)
                assert(o.scale>=1 or width>o.w-2*TAB_PAD)
                if p==1 and set==1 then assert(o.scale>=.6) end
            end
            assert(total<=w-2*TABS_X+1e-9)
        end
    end
end
