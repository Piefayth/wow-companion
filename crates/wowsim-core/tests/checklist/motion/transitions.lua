local send, transitions = WC.Send, 0
WC.Send = function(event, heard)
    assert(event == "COMPANION_HEARD" and (WC.Link.Unheard() == nil) == heard)
    transitions = transitions + 1
end
show(true) show(true) show(false) show(true) show(false)
assert(transitions == 4)
WC.Send = send
