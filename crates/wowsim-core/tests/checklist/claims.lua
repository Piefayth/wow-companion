CompendiumEGLink = { npc = {}, object = {}, quest = {}, vendor = {}, trainer = {}, loot = {}, lootOf = {}, flight = {}, route = {}, item = {}, also = {},
	builds = { "1.60.1.71139" }, repo = "JIVESCORP/eg-link-output-wowf", commit = "c0ffee", product = "wowf",
	credit = "Data from Efficient Games (https://efficient.games), licensed under CC BY 4.0 (https://creativecommons.org/licenses/by/4.0/)." }
local m = MAP
CompendiumEGLink.npc[900] = "Claimed Vendor\tGeneral Goods\tH\t30\t30\t0\tHumanoid\tblackMarketAuctioneer;merchant;trainer\t" .. m .. ",550,560\t\t\t1\t2\t1\t3\t\tH5"
CompendiumEGLink.vendor[900] = "i159,5,1,7,30/27/25//,i2589x2+c5x10+c6x3+i77x1\t1\t3"
WowCompanionItems.data = "\n159\tClaimed Cloth\t\t\t0\n200\tWare 200\t\t\t0\n2589\tClaimed Clam Bag\t\t\t0\n2934\tWolf Pelt\t\t\t0\n"
CompendiumEGLink.item[200] = "8\t"
CompendiumEGLink.npc[3] = "Seen Three\t\t\t5\t5\t0\tBeast\t\t\t\t\t\t\t1\t1\t\t"
CompendiumEGLink.npc[4] = "Seen Four\t\t\t5\t5\t0\tBeast\t\t\t\t\t\t\t1\t1\t\t"
CompendiumEGLink.trainer[900] = "2153,0,165,15,/50///;2094,34,40,1,////\t1\t3"
CompendiumEGLink.npc[901] = "Claimed Wolf\t\t\t10\t12\t1\tBeast\t\t\t\t\t\t\t1\t2\t" .. m .. ",400,400;" .. m .. ",420,410\tH2"
CompendiumEGLink.npc[8] = "Seen Vendor\t\tH\t30\t30\t0\tHumanoid\tmerchant;binder\t" .. m .. ",520,520\t\t\t1\t\t1\t4\t\tH5"
CompendiumEGLink.vendor[8] = "WARES\t1\t4"
CompendiumEGLink.npc[907] = "Glimpsed Vendor\t\tH\t30\t30\t0\tHumanoid\tmerchant\t" .. m .. ",600,600\t\t\t1\t\t1\t4\t\tH5"
CompendiumEGLink.quest[777] = "Claimed Errand\t12\t9\t14\t778\t2;95\tmonster,901,3;item,159,2\t250\t1450\t2589,1\t\tH\t1\tn900\tn8\t\t1,,12500,125"
local many = { "777", "778@14" }
for q = 1000, 1299 do many[#many + 1] = tostring(q) end
CompendiumEGLink.zoneQuests = { [m] = table.concat(many, ";") }
CompendiumEGLink.quest[778] = "Claimed Errand Two\t13\t9\t\t\t95\t\t\t\t\t\tA\t1\t\t\t777"
CompendiumEGLink.also[777] = "3\t2\t1\t1000"
CompendiumEGLink.item[159] = "900\tnpc:901;npc:901|group;npc:901|quest;object:903;object:904;item:2589;fishing:" .. m .. ";fishing:" .. m .. "|luremaster:2"
CompendiumEGLink.loot["npc:901|group"] = "3,0,0,3\t159,1,1\t1\t2"
CompendiumEGLink.loot["npc:901"] = "12,2,1,5\t159,2,6\t1\t2"
CompendiumEGLink.object[903] = "Claimed Clam\t3\t\t" .. m .. ",450,450\t\t\t1\t2"
CompendiumEGLink.loot["object:903"] = "0,0,0,7\t159,1,1\t1\t2"
CompendiumEGLink.loot["object:904"] = "0,0,0,3\t159,3,4,1\t1\t2"
CompendiumEGLink.loot["item:2589"] = "0,0,0,4\t159,4,1\t1\t2"
CompendiumEGLink.loot["fishing:" .. m] = "0,0,0,6\t159,2,2\t1\t2"
CompendiumEGLink.loot["fishing:" .. m .. "|luremaster:2"] = "0,0,0,3\t159,1,1\t1\t2"
CompendiumEGLink.loot["npc:901|quest"] = "20,0,0,20\t159,8,8;2934,5,5;3000,2,2,0,1\t1\t2"
CompendiumEGLink.lootQuest = { ["npc:901|quest"] = "777:6,1,1,4:159,3,3/778:14,0,0,16:159,5,5" }
CompendiumEGLink.lootOf["npc:901"] = ";|group;|quest"
CompendiumEGLink.lootOf["object:903"] = ""
CompendiumEGLink.lootOf["object:904"] = ""
CompendiumEGLink.lootOf["item:2589"] = ""
CompendiumEGLink.flight[900] = "5"
CompendiumEGLink.flight[8] = "6"
CompendiumEGLink.route[5] = "6,100////,95,5-6,1,2"
CompendiumDropTables = { mob = {}, item = {}, repo = "valcheffnet/DropTables", commit = "c0ffee", built = 0, submissions = 1,
	imports = { { id = "blackthornes-mit", name = "A beta harvest", licence = "MIT" } },
	credit = "Forever Drop Tables contributors, https://github.com/valcheffnet/DropTables; CC BY-SA 4.0" }
CompendiumDropTables.mob[901] = "10\t12\t10,9,8,50,6,7,6,6,40,5\t159,3,6\t\t\t" .. m .. ",1260,10\t" .. m .. ",10\t2,10\t159,2,4"
CompendiumDropTables.mob[902] = "5\t6\t4,4,4,0,0,4,4,4,0,0\t159,1,1\t2\t2934,2,2\t" .. m .. ",1275,4\t" .. m .. ",4\t0,4\t159,1,1"
CompendiumDropTables.item[159] = "901;902\t"
CompendiumDropTables.item[2934] = "\t902"
