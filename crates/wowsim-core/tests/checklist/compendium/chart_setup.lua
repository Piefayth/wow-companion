HarvestChecklist = {
    Sources={Market=function() return WC.Market end, Trade=function() return WC.Trade end},
    BookFormat={money=tostring},
    BookStore={dirty=function(kind) assert(kind=="list"); dirty=true end}
}
function LIST_DIRTY() return dirty end
function CLEAR_DIRTY() dirty = false end
