act({steps={{kind="macro",name="Taken",body="/wave"},{kind="macro",name="New",body="/wave"}}})
assert(problem:match("^macro step refused: .*already exists at 7"))
assert(recorded=="created macro New at 9")
