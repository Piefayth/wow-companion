"""Writes addon/Harvest/Summons.lua: every creature a player's spell can summon under its
control, for the one-time removal of the friendly sightings Harvest journaled of them before
Units.lua skipped player-controlled creatures (Model.lua's Unsummon; deleted with it).

    python -I tools/make_summons.py

From the client's own tables for the game's build (tools/gamedata.py): a player's spell is
one a skill line teaches (SkillLineAbility) or an item casts (ItemEffect), and every spell
those trigger (SpellEffect's EffectTriggerSpell); its summons are its SpellEffect rows of
Effect 28 (SUMMON: EffectMiscValue_0 the creature, EffectMiscValue_1 its SummonProperties)
under a SummonProperties Control of 1 (guardian), 2 (pet) or 3 (possessed), and of Effect 56
(SUMMON_PET). Build 71139: 288 creatures. The same creature can also be an NPC's (Earthbind
and Windfury Totem, Voidwalker) or stand in the world (the pet shops' critters), so the list
alone never decides a record: Unsummon takes only sightings friendly to the player.
"""
import collections
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gamedata  # noqa: E402

OUT = os.path.join(HERE, "..", "addon", "Harvest", "Summons.lua")


def summons():
    control = {int(r["ID"]): int(r["Control"]) for r in gamedata.table("SummonProperties")}
    effects = collections.defaultdict(list)
    for r in gamedata.table("SpellEffect"):
        effects[int(r["SpellID"])].append(r)
    todo = [int(r["Spell"]) for r in gamedata.table("SkillLineAbility")]
    todo += [int(r["SpellID"]) for r in gamedata.table("ItemEffect") if int(r["SpellID"] or 0)]
    player, out = set(), set()
    while todo:
        spell = todo.pop()
        if spell in player:
            continue
        player.add(spell)
        for r in effects.get(spell, []):
            if int(r["EffectTriggerSpell"] or 0):
                todo.append(int(r["EffectTriggerSpell"]))
            effect, creature = int(r["Effect"]), int(r["EffectMiscValue_0"] or 0)
            if creature and (effect == 56 or effect == 28 and control.get(int(r["EffectMiscValue_1"] or 0)) in (1, 2, 3)):
                out.add(creature)
    return sorted(out)


def main():
    ids = summons()
    lines = ["-- Written by tools/make_summons.py from the client's tables, build %s: the %d creatures a"
             % (gamedata.BUILD, len(ids)),
             "-- player's spell can summon under its control. Read only by Model.lua's Unsummon, the one-time",
             "-- removal of the friendly sightings journaled of them; deleted with it.",
             "Harvest.Summons = {"]
    for i in range(0, len(ids), 12):
        lines.append("\t" + " ".join("[%d] = true," % n for n in ids[i:i + 12]))
    lines.append("}")
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")
    print("%d creatures -> %s" % (len(ids), os.path.normpath(OUT)))


if __name__ == "__main__":
    main()
