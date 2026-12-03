-- Written by tools/make_summons.py from the client's tables, build 1.60.1.71139: the 288 creatures a
-- player's spell can summon under its control. Read by Kills.lua (a kill with no unit to ask
-- whose it is: one of these may be a player's) and by Model.lua's Unsummon and Loot.lua's
-- unsummon, the one-time removal of every record of them. Written again for a new build.
Harvest.Summons = {
	[416] = true, [417] = true, [1860] = true, [1863] = true, [2523] = true, [2630] = true, [2671] = true, [2673] = true, [2674] = true, [2675] = true, [2676] = true, [2678] = true,
	[3527] = true, [3570] = true, [3573] = true, [3579] = true, [3619] = true, [3902] = true, [3903] = true, [3904] = true, [3906] = true, [3907] = true, [3908] = true, [3909] = true,
	[3911] = true, [3912] = true, [3913] = true, [3968] = true, [4277] = true, [4781] = true, [5873] = true, [5874] = true, [5913] = true, [5919] = true, [5920] = true, [5921] = true,
	[5922] = true, [5923] = true, [5924] = true, [5925] = true, [5926] = true, [5927] = true, [5929] = true, [5950] = true, [6012] = true, [6112] = true, [6867] = true, [7366] = true,
	[7367] = true, [7368] = true, [7380] = true, [7381] = true, [7382] = true, [7383] = true, [7384] = true, [7385] = true, [7386] = true, [7387] = true, [7388] = true, [7389] = true,
	[7390] = true, [7391] = true, [7392] = true, [7394] = true, [7395] = true, [7398] = true, [7399] = true, [7400] = true, [7402] = true, [7403] = true, [7412] = true, [7413] = true,
	[7414] = true, [7415] = true, [7416] = true, [7423] = true, [7424] = true, [7425] = true, [7464] = true, [7465] = true, [7466] = true, [7467] = true, [7468] = true, [7469] = true,
	[7483] = true, [7484] = true, [7486] = true, [7487] = true, [7527] = true, [7543] = true, [7544] = true, [7545] = true, [7546] = true, [7547] = true, [7549] = true, [7550] = true,
	[7553] = true, [7554] = true, [7555] = true, [7556] = true, [7559] = true, [7560] = true, [7561] = true, [7562] = true, [7565] = true, [7566] = true, [7567] = true, [7568] = true,
	[7569] = true, [7570] = true, [7863] = true, [8376] = true, [8615] = true, [8668] = true, [8776] = true, [8836] = true, [8937] = true, [9656] = true, [9657] = true, [9662] = true,
	[9687] = true, [9688] = true, [9689] = true, [9936] = true, [9937] = true, [10259] = true, [10467] = true, [10557] = true, [10598] = true, [10656] = true, [10718] = true, [10980] = true,
	[11100] = true, [11101] = true, [11199] = true, [11200] = true, [11236] = true, [11325] = true, [11326] = true, [11327] = true, [11636] = true, [11637] = true, [12257] = true, [12419] = true,
	[12426] = true, [12473] = true, [14143] = true, [14305] = true, [14362] = true, [14434] = true, [14444] = true, [14465] = true, [14466] = true, [14629] = true, [14630] = true, [14631] = true,
	[14632] = true, [14633] = true, [14751] = true, [14752] = true, [14755] = true, [14756] = true, [14878] = true, [15186] = true, [15304] = true, [15358] = true, [15361] = true, [15429] = true,
	[15463] = true, [15464] = true, [15661] = true, [15698] = true, [15699] = true, [15705] = true, [15706] = true, [15710] = true, [15720] = true, [15721] = true, [15901] = true, [16069] = true,
	[16085] = true, [16111] = true, [16445] = true, [16456] = true, [16547] = true, [16548] = true, [16549] = true, [16701] = true, [17003] = true, [17254] = true, [17255] = true, [23909] = true,
	[55571] = true, [55574] = true, [71488] = true, [185317] = true, [202079] = true, [202387] = true, [202390] = true, [210750] = true, [212157] = true, [214589] = true, [217945] = true, [220064] = true,
	[222052] = true, [222416] = true, [227464] = true, [227673] = true, [227674] = true, [229452] = true, [230834] = true, [232335] = true, [232380] = true, [232997] = true, [234472] = true, [234577] = true,
	[235291] = true, [241334] = true, [242892] = true, [243019] = true, [249698] = true, [249699] = true, [249700] = true, [249702] = true, [252588] = true, [259842] = true, [260580] = true, [261680] = true,
	[262049] = true, [262539] = true, [263559] = true, [265155] = true, [265223] = true, [265747] = true, [265797] = true, [266025] = true, [266735] = true, [266912] = true, [267842] = true, [268677] = true,
	[268707] = true, [268744] = true, [268840] = true, [269795] = true, [269862] = true, [271368] = true, [271636] = true, [271867] = true, [271870] = true, [271874] = true, [271875] = true, [271876] = true,
	[271877] = true, [271878] = true, [271888] = true, [271889] = true, [271890] = true, [271891] = true, [271892] = true, [271893] = true, [271913] = true, [271914] = true, [271915] = true, [271972] = true,
	[271979] = true, [271980] = true, [271993] = true, [272012] = true, [272020] = true, [272328] = true, [272329] = true, [272330] = true, [273391] = true, [273554] = true, [273956] = true, [274028] = true,
	[274297] = true, [274334] = true, [274412] = true, [274947] = true, [274983] = true, [275364] = true, [275487] = true, [276331] = true, [276642] = true, [277818] = true, [277985] = true, [277993] = true,
}
