assert(start(1,1)) calibrated()
for q=1,18 do
    play(true) play(true) drain(q)
    assert(sounds[2*q-1]==1+(q-1)%16 and sounds[2*q]==sounds[2*q-1])
    assert(#views==q)
end
assert(not start(21,19) and not start(18,18))
