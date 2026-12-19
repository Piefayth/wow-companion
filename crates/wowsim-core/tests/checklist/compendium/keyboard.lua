SimpleControllerKeyboard = {
    OnClosed=function(fn) assert(not keyboardClosed); keyboardClosed=fn end,
    Edit=function() error("Search opened the optional keyboard") end,
}
