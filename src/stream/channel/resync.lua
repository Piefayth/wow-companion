requests=0
WC.Strip={Post=function(cmd) assert(cmd.kind=="stream") requests=requests+1 end}
assert(start(1,1)) calibrated() play(true) play(true) drain(1)
assert(requests==1 and #views==0 and writes==1)
play(true) play(true) drain(2)
assert(writes==1 and #views==1 and views[1].kind=="panel" and views[1].body==nil)
assert(views[1].rev==42 and views[1].page==40 and views[1].job==1 and views[1].writer==3)
assert(start(4,4) and requests==2)
