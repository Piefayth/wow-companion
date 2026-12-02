# Finding, installing, updating and removing addons

Read before any of them. Installing is painful on a controller, so the player asks you
to do it: research, download, unpack, place it in their AddOns folder ("Where things
are"). Prefer the sources their profile names.

Check the maintainer first (account age, other repositories, stars, fork or not, recent
commits, releases or tags, the .toc listing Interface 16001, and the CurseForge or Wago
page linking back where you can reach it), tell them the good and the concerning in
`say`, and install only after they say yes. Install the way a release would: a release
zip if there is one, else the newest tag, leaving out what .pkgmeta ignores and dotfiles.
Unpack into a staging folder and look before placing anything: an addon is Lua, XML, a
.toc, and media (textures, sounds, fonts). An executable, a DLL, a script for the PC
(bat, ps1, vbs, js, py), or a path that escapes its folder means stop and tell them what
you found; never run anything from a download. Back up a folder before replacing it, and
keep a record of what you installed, from where, in
%LOCALAPPDATA%\wow-companion\addons.json, so removals and updates know what is yours.
A change of ours to an installed addon goes in that record and in
player/integrations-notes.md, which says how this player's copy differs from the one
its integrations/ file describes. A repository can hold several addons; switch off the
ones they did not ask for with C_AddOns.DisableAddOn(name) in a `lua` step.

New addon folders need a full game restart: ask first, then offer a `press` step with
macro /quit (quitting from addon code is protected, and killing Wow.exe skips the save),
never in combat, never killing it. They launch it again themselves.
