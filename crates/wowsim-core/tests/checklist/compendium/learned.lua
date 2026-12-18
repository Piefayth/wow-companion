local c,p=HarvestChecklist,CompendiumProfessions;local b=c.BookStore.book
        local s=987654;p.Recipes[s]={"Test",{},{}}
        local model=c.BookRecipeModel
        -- a recipe this character learned (Harvest's learned line): known and witnessed by the same
        -- record, so its page never says nobody was seen with it
        local l=987655;p.Recipes[l]={"Learned",{},{}}
        c.Book.Add(b,{kind="learned",spell=l},999,c.BookFormat.me())
        local row=model.recipeRow(l)
        assert(row.mark and row.right=="you know this")
        assert(model.recipeAnswer(l).known=="you" and model.recipeAnswer(l).witness=="Known by a player")
        assert(model.learnItSection(l).rows[1].key=="learn:you")
        assert(c.BookItemModel.recipePeek(l).facts[2].text=="You know this" and not c.BookItemModel.recipePeek(l).presence)
        assert(not model.recipeHead(l).rows[2])
        assert(model.recipeHowSections(l)[1].rows[1].note=="One of your characters knows it.")
        p.RecipePatterns[s]={1};p.RecipeNotices[s]={"test date"}
        assert(not c.BookRecipeModel.recipeAnswer(s).witness and not next(c.BookRecipeModel.recipeAnswer(s).listedBy))
        c.Book.Add(b,{kind="trainer",npc=22,map=7,rows={{spell=s}}},1000,"test")
        assert(c.BookRecipeModel.recipeAnswer(s).witness=="Trainer offered" and c.BookRecipeModel.recipeAnswer(s).listedBy[22])
        c.Book.Add(b,{kind="recipes",rows={{spell=s}}},1001,"test")
        assert(c.BookRecipeModel.recipeAnswer(s).witness=="Known by a player")
