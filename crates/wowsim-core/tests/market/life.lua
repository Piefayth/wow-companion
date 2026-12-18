function start()
    store, out, dt, group = {}, {}, 0, 0
    function emit(r)
        assert(not r.guid and not r.left and not r.late)
        r.line=M.Line(r,dt)
        r.group_now=group
        out[#out+1]=r
    end
    m=M.new(store,emit)
end
function kill(guid,id,now)
    return M.Kill(m,guid,now,{npc=id,group=group,map=1413,x=500,y=500})
end
function source(guid,src,id,window,cast,copper,items)
    return {guid=guid,src=src,id=id,window=window,group=group,map=1413,x=501,y=499,cast=cast,copper=copper,items={[2589]=items}}
end
function reload(guids)
    m=M.new(store,emit)
    for _,guid in ipairs(guids) do M.Verdict(m,guid,false,group) end
end
