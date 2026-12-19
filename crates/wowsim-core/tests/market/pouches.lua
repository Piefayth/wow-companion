local stacks,cloth,purse
function pouches(initial)
    start()
    stacks,cloth,purse=initial,0,1000
    M.Money(m,purse)
end
local function counts()
    local total=0
    for _,n in ipairs(stacks) do total=total+n end
    return {[5523]=total>0 and total or nil,[4306]=cloth>0 and cloth or nil}
end
local function slot(b,i)
    if stacks[i]>0 then return 5523,stacks[i] end
end
function lock(i,locked)
    M.Lock(m,0,i,{id=5523,locked=locked,loot=true,stack=stacks[i]},false,counts)
end
function close(coin)
    M.Closed(m,false)
    for _,part in ipairs({math.floor(coin/2),math.ceil(coin/2)}) do
        purse=purse+part
        M.Money(m,purse)
    end
end
function remove(i,n)
    stacks[i]=stacks[i]-1
    cloth=cloth+n
end
function bags() M.Bags(m,slot,counts) end
