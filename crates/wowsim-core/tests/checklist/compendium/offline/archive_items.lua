local function decode(cp)
    assert(cp.format == K.FORMAT)
    return K.UnpackDir("book.items", cp.blocks["book.items"], cp.cut)
end
local a,b = HarvestChecklistDB.checkpoint, HarvestArchiveDB
assert(a.cut == b.cut and a.root == b.root and a.install == b.install and a.generation == b.generation)
local x,y=decode(a),decode(b)
assert(K.Keys(x)())
same(x,y,"archive items")
