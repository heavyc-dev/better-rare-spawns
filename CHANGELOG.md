# Changelog

## 1.5.4

- The journal's "killed X / Y" line shows a completion percentage, for example "killed 7 / 12 (58%) in Elwynn
  Forest". The percentage is rounded down, so 100% means every rare.
- The count and percentage follow everything the list is narrowed by - the tab, zone, level range and search -
  not only the zone. The "Not killed yet" tab counts the rares it would list if killed ones were shown too.

## 1.5.3

- A rare's journal page has a "Killed" checkbox to mark it as killed by hand, for kills made before you had the
  addon. A marked rare gets the tick on its pin and journal row, leaves the "Not killed yet" tab and counts toward
  your progress. A kill the addon logged itself cannot be unticked.
- The journal's "killed X / Y" count is for the zone when the list is narrowed to one (the "This zone" tab or the
  zone list), for example "killed 7 / 12 in Elwynn Forest".
- The journal's "killed X / Y" line is printed in the darker ink of the page text, centred above the page number,
  and no longer runs into the bottom-right rare of a full page.

## 1.5.2

- World map pins are redrawn as soon as the map changes zone on every client. On a client that does not announce
  the change the way the addon listened for, the previous zone's pins could stay for up to ten seconds.

## 1.5.1

- Sightings, deaths and guild sync messages the game holds back for sending too fast are now sent again a few
  seconds later, instead of being lost. Messages the game refuses outright (not in a guild or group, inside an
  instance) are dropped as before.

## 1.5.0

- QuestieDB is now required. The game will not load the addon without it, and the CurseForge app installs it
  alongside, so every rare and its drops are known from the start, not only the ones you have seen.
- `/brs import` and the "Re-read QuestieDB" button say QuestieDB is not ready yet when it is still loading,
  rather than that it is not installed.

## 1.4.3

- The minimap button's tooltip, the journal, the options window and the world map button's tooltip are titled
  "Better Rare Spawns" rather than "Rare Spawns".

## 1.4.2

- The journal's zone, level and sort lists are drawn by the addon itself. Opening them through the game's menu
  could raise "blocked from an action only available to the Blizzard UI".

## 1.4.1

- Fixed "BetterRareSpawns has been blocked from an action only available to the Blizzard UI" when a rare was
  targeted with the skull marker option on.
- The skull marker option is gone: the game does not let addons set raid markers, so it never marked anything.

## 1.4.0

- Works with OpenMap: on its seamless world map the rare pins sit above its art, keep their size as it zooms,
  and show for every zone in view. The show / hide switch is in OpenMap's menu there ("Rare spawns"), and can
  be starred onto its button tray.
- A small window says so once after the update. `/brs news` shows it again.

## 1.3.1

- A macro called "BRS Scan" is made at first login when a general macro slot is free. Drop it on an action
  bar: it does the same as the scan key and follows you the same way, for those who would rather click a
  button or keep the key they already use. Delete it and it stays gone.
- `/brs macro` puts that macro on your cursor, making it again if needed.

## 1.3.0

Sharing
- A rare's name from another player is refused when it contains a line break or other control character. Such
  a name could have added a command of its own to the alert card's and the scan key's targeting macro.
- A sighting that arrives just after the rare's death no longer raises an alert for it.
- An old death heard in a guild sync only sets the timer. It no longer stops tracking or closes the alert card,
  and neither does a death on another layer.
- A respawn time measured by someone else can refine a window you measured, but not move it far. Where you
  have measured nothing it is shown as a guild window, as before.
- A creature that was reported as a rare and turned out not to be one is not learned again in the same session.

Timers
- Time spent on another layer no longer counts as a measured respawn when you come back.
- A sighting on another map no longer keeps the coordinates of the previous one.

Journal
- `/brs journal <text>` shows the text in the search box, so the filter can be cleared there.
- A rare's page shows new drops after you loot it, without having to open another page first.
- The Hide / Unhide button changes its label at once.

Other
- The zone list is redrawn once for a burst of updates (a guild sync) instead of once per message.
- "WANTED" notices and shift-click to chat use the client's current functions.
- `/brs debug` is gone: it switched nothing.

## 1.2.1

- The X on the alert card now closes it in combat too. Before, the card stayed until the fight was over.
  Right-clicking it in combat, or its timer running out, takes it out of sight at once.

## 1.2.0

Waypoints
- Tracking can be stopped: click the tracked map pin or list row again, or type `/brs untrack`. It also stops
  by itself when the tracked rare dies.
- With TomTom, a new waypoint replaces the previous one instead of adding another arrow, and stopping removes
  it. A map pin you placed yourself is no longer cleared.

Sharing
- A rare you only know from another player's report is treated as a guess until you see it yourself. If the
  creature turns out not to be a rare it is forgotten instead of alerting.
- Players with the same name on different realms are no longer mixed up (one of them could be taken for you).
- `/brs sync` and the login sync no longer ask the guild when guild sharing is turned off.

QuestieDB
- An import that fails no longer blocks `/brs import` until a reload.
- The import at login looks for QuestieDB a few more times when it is not ready yet.

Zone list and camp bar
- A rare reported from the next zone no longer shows that zone's coordinates as if they were in yours: its list
  row, hover card and waypoint now point at the right map.
- No more "spawns near here" notices while on a flight path.
- The camp bar closes when the rare it was waiting for turns out not to be one.

Other
- Learning a rare or a spawn point updates that one rare instead of rebuilding the whole list.
- Settings saved by the very first versions are migrated like any other.

## 1.1.1

- The camp bar no longer pops up by itself at spawn points. Turn it back on in the options, or open it any time
  with `/brs camp`.

## 1.1.0

Fixes from a full review of the addon.

Sharing
- Messages from other players are checked much more strictly: whole numbers only, real layer ids, no UI escape
  codes in rare names. Whispers are ignored, and timer sync requests are only answered in the guild.
- Other players can no longer flood you: each sender is rate limited and can teach at most a few new rares per
  session, and only when "learn new rares" is on.
- Guild sync now shares learned spawn windows as windows. They are used until you measure your own, and no
  longer wear down real measurements.
- Live sightings go out before sync traffic. Group sharing works in dungeon finder and LFR groups.
- `/brs sync` tells you when receiving is turned off.

Timers
- A rare seen on another layer no longer hides the death timer on your layer.
- A sighting that arrives just after a kill no longer shows the rare as up again.
- Looking at or looting a corpse again no longer moves the death time later.
- Old layer data is cleaned up automatically.
- Spawn-window notices no longer fire falsely after changing layers or turning notices back on.

Detection
- Skinning, mining, herb gathering, pick pocketing and fishing no longer count as a kill or a drop. Drops count
  once per corpse.
- Spawn points are only learned when the rare is close, not from a distant nameplate.
- Rares found only through a map vignette stay unconfirmed and are not shared until you see one.
- Death yells no longer count as sightings.
- The scan key and alert card use the name as your client spells it on non-English clients.

Map, minimap and windows
- Continent map pins are placed correctly for fresh sightings and show each rare once.
- Only the tracked waypoint sits on the minimap edge.
- Smoother zooming on busy maps, and pins created in combat still let right-click zoom out.
- `/brs camp` from further away no longer closes after a few seconds, and camping works in caves and towns.
- The journal's Wanted checkbox no longer covers the All rares tab, and the drop search no longer floods the
  server with item requests.
- Hover cards follow the row under the cursor, and the map no longer closes cards opened by other windows.
- Options "Defaults" now hides the tracker and resets the minimap button position.

## 1.0.0

First public release.

- Alerts with a click-to-target card when a rare is found by nameplate, mouseover, target, scan key, yell or a
  report from guild or group.
- Respawn timers learned from what you witness, shown as spawn windows.
- World map and minimap pins coloured by timer state, one pin per rare with the rest on hover, and minimap pins
  across zone borders.
- Rare journal in the spellbook frame: search and filter by name, zone, level, drop or pet family, with each
  rare's drops, quests and spawn points.
- Kill log, wanted list, camp bar, spawn-window notices, announce button and guild timer sync.
- Scan key that targets any rare near you, bindable from the options window.
- Minimap button with a data broker feed, and a setup check at first login.
