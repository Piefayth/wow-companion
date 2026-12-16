# Compendium update

## Before installing the format 20 addons

If you use a private Harvest archive, rebuild it first. Use the updated source checkout on the PC holding your journal copies.

1. From the checkout root, run `python -I tools/guard.py tools/harvest_archive.py`. Wait for `Built and verified Harvest_Archive`. If verification fails, stop before installing. This command leaves your saves and raw journal copies alone.
2. Install the updated addons, keeping the private `Harvest_Archive` folder in AddOns.
3. Run `/reload` in WoW.

The Compendium reads the new archive during addon loading and folds any newer chunks from your save. The archive must match the installed client build. Repeat the rebuild after a client update.

If you reload the new addons first, the Compendium ignores older checkpoints and archives. A complete journal can rebuild in game. If earlier chunks have been pruned, you’ll see a missing-history warning and only the available history. That partial replay leaves your old checkpoint intact. Run the command above, then `/reload` again to recover the full history.
