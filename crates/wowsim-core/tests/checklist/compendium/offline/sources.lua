HarvestChecklist.Sources = {
    Places = function()
        local d = CompendiumPlaces
        if type(d) == "table" and (type(d.mine) == "table" or type(d.shipped) == "table") then return d end
    end
}
