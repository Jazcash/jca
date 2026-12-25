# JCA changes

<!--
Player-facing changelog, shown on jazcash.com/jca/changes (the site reads this file).
One "## YYYY-MM-DD" heading per day, newest first, with "- " bullet points under it.
Add an entry when deploying a change players will notice, whether it's in the gametype, the
website (jazcash.com/jca) or the server setup; leave out internal changes.
Markdown: only `backticks` (commands) and [text](url) links are rendered.
-->

## 2026-12-25
- Live page and replays: hold the new Scoreboard button to see the game's own scoreboard. A replay's controls hide after a few seconds while it plays; move the mouse or tap the picture to bring them back. Clicking the picture no longer takes the keyboard away from the page. In fullscreen, the mouse wheel switches player. Free cam is gone.
- Live page: it no longer sometimes opens with a broken third-person view.
- Live page and replays: your phone's screen stays on while you watch.

## 2026-12-23
- Jazbot, a neural-network bot, now plays you while you wait for others. Join a team when nobody else is playing and it joins the other side a few seconds later. It leaves as soon as a second player joins, who takes over its side and its score. It knows 8 maps so far: wfca1, wca3, cwM1, cwM2, cwL4, sandboxb5, ourpackagebeta3 and phca2xl. It can see through walls and doesn't have a human's reaction delay, however, it doesn't use the machinegun, lasergun or electrobolt. Rounds against it don't count for skill ratings or stats.

## 2026-12-22
- Dust 2 is in the map rotation as `oxodm1_spawnfix`. Teams now start at the CT and T spawns from Counter-Strike, with room for 8v8, instead of at random spots around the map.
- First Rebirth is back in the map rotation as `firstrebirth_visfix`, a fixed version that should stop players turning invisible in midair, mostly in the middle of the map. It's a new download the first time you play it.
- [Live page](/jca/live) and replays: spectators' names (and the join queue's) now link to their player pages, like the players' names on the scoreboard.

## 2026-12-20
- A new server, JCA - EU (Nuremberg 2), is on trial. It's in the same city as JCA - EU (Nuremberg) but with a different host (Hetzner rather than netcup). If it plays better, it will take over and the original Nuremberg server will be shut down. Like the others, it shares skill ratings, stats, the leaderboard and the Hall of Fame, and it has its own tab on the [Live page](/jca/live).
- [Leaderboard](/jca/leaderboard): players on the same rounded skill are now listed in their exact skill order. Before, a tie could show them the wrong way round, so the up/down arrows next to them looked wrong.

## 2026-12-17
- Skill changes now show to two decimal places (`Skill: 98 (+0.03)` in the console, and on the round and game pages). A heavy favourite winning only moves ratings by a few hundredths, which used to show as `+0.0`.

## 2026-12-15
- AFK players are now caught before the round starts instead of after 30 seconds: if you don't move, look around or press anything between spawning and "Fight!", you're moved to spectator just before the round begins. That way an AFK player no longer counts towards their team's skill (and win chance) for a round they aren't playing. The old 30-second mid-round check is gone.
- The predicted win chance ("Alpha is 60% favoured") now shows just before "Fight!", once the teams for the round are final, instead of when the countdown starts. If players are moved to balance the teams, chat still says who moved when the countdown starts.

## 2026-12-10
- The [Donate page](/jca/donate) now shows the messages donors leave with their Ko-fi donations (unless the donation is private).
- New vote: `callvote dynamic_ammo 1` gives you ammo for each player on the enemy team. Per enemy: Electrobolt, Riotgun and Grenade Launcher 5, Rocket Launcher 10, Machinegun and Plasmagun 30, Lasergun 50 (Lasergun tops out at 255). So in a 2v3 the 2 players get 15 EB shots each and the 3 players get 10. `callvote dynamic_ammo 0` turns it off. Rounds are still rated. While it's on, the server's name in the server browser ends in " - Dynamic Ammo".
- While anon mode is on, the server's name now ends in " - Anon Mode" (it was " - Anon").

## 2026-12-09
- You can now `callvote kickban <player>` to kick someone and keep them out for 15 minutes.
- Predicted win chances are more realistic. Checked against about 8,000 past rounds, they were too confident: teams called 80% favourites only won about 75% of the time. They now come out a little closer to 50/50, which matches real results better. Each round also moves ratings slightly less, and teams are auto-balanced a little less often.
- JazHUD: a new optional HUD that shows your health as four segments of 75HP, one per EB shot, coloured by how many more you can take: green 4, yellow 3, orange 2, red 1. It downloads automatically when you join. Type `cg_clientHUD jazhud` in the console to try it, and `cg_clientHUD 0` to go back to the default HUD. Everything else looks like the default HUD, and on other servers it is the default HUD.
- JazHUD while spectating: the game uses a separate HUD setting for spectators, so also type `cg_specHUD jazhud` to see JazHUD when you're watching someone (`cg_specHUD 0` to go back).

## 2026-12-08
- A second JCA server, in Nuremberg (Germany), for players further east. It shares skill ratings, stats, the leaderboard and the Hall of Fame with the London server, so your rating follows you whichever one you play on. Hall of Fame medals are announced on the server where they were won.
- The servers are called JCA - EU (London) and JCA - EU (Nuremberg) in the server browser (London was JCA London).
- The [Live page](/jca/live) has a tab for each server (it opens on the busier one), each with its own in-browser view, scoreboard and Join link. "Notify me" counts players on any server.
- The [Games page](/jca/games) shows which server each game was played on, and can show one server's games only.

## 2026-12-06
- Live page and replays: if your browser isn't using your graphics card (hardware acceleration off, or turned on without restarting the browser), a warning above the game view now says so and how to fix it. Without it the view runs at about 1 frame a second.
- Map downloads: the [Maps page](/jca/maps) has every map on the server in one zip (about 1.3GB), so you can install them all before joining instead of waiting at each new map. Each map can also be downloaded on its own, along with any texture packs it uses: the game only downloads the map itself, so some converted Quake 3 maps showed missing textures.
- 15 new maps are in the rotation. See the [Maps page](/jca/maps) for the full list.
- Some maps are out of the rotation: the least popular ones in the map vote, and a few where players kept getting telefragged at spawn. Those may come back if a fix for them turns up. They're all still on the server, so `callvote map` still works for them. The rotation is now 71 maps.
- Player names on the website keep their colours when you hover them; only the underline turns green. Before, just the uncoloured parts of a name went green.
- Live page and replays: clicking an eye on the scoreboard now stays on that player, going straight back to them every time they respawn, until you click another eye. Copied replay links remember who you're following.
- The player the view is showing is now marked on the scoreboard with a white eye and a white bar on the left of their row (they were red and yellow).
- Replays can be shared at a moment, like YouTube and Twitch: Copy link at m:ss on a replay page (or the link icon in its controls) copies a link that starts the replay there. Links take `?t=1m23s` or plain seconds (`?t=83`).
- The website is always dark now. Some visitors still saw it in light mode when their computer was set to light.

## 2026-12-05
- Automatic balancing can now move a single player in very lopsided uneven games: when a team is 90% or more favoured in a 4v3 (say), one player from the bigger team may move to the smaller one if that's fairer than any swap. A 4v3 at 97% stayed that way because the best swap only reached 79%, while moving one player would have made it 58%.
- Replay marks: type `mark` in the console during a game (players and spectators) to mark that moment for the replay, or add a short note: `mark triple EB`. On the game's [replay page](/jca/games), every mark shows as a line on the trackbar in the marker's team colour (yellow for spectators) and in a list under the view with who marked it and their note; click one to jump to 10 seconds before it. Tip: bind it to a key, e.g. `bind m mark`.
- When everyone has left the server for 30 seconds, it goes back to wfca1, so the next game starts there.
- The site now says "Skill" everywhere, like the in-game scoreboard, instead of "Rating" (leaderboard, player, game and round pages). The console line after each round says `Skill: 71 (+0.3)` too.
- The game view on the Live page and in replays now shows how many enemies are alive at the top of the screen, and the right count for your team (one side was blank or showed the other team's number).
- Replays: every game from about the last week has a Watch button on the [games page](/jca/games) and on its game page. It plays the game in your browser with the scoreboard beside it as it was at that moment: pause, skip back and forward, seek, change speed, jump to a round, switch players or fly around. You can also download the demo to watch it in Warfork.
- Player names on the site are now white unless they have colours in them, as in game, instead of red or blue for their team on the game and round pages.
- The site now lists [games](https://jazcash.com/jca/games) instead of rounds. Each game has its own page with the final score, everyone's totals for the game (including their rating change) and a summary of every round, which links to the round's own page as before. The full [round list](https://jazcash.com/jca/rounds) is still there too.
- Anon mode (`callvote anon`) now shows names as blank instead of "Anonymous" in the scoreboard, kill feed, chat and crosshair. Server messages and the [live page](https://jazcash.com/jca/live) still say "Anonymous".
- Fixed the [live page](https://jazcash.com/jca/live) tab closing itself in free cam: Ctrl was a fly-down key, and Ctrl+W closes the browser tab. Use C or Space to fly down and up.
- The spectator that shows the game on the [live page](https://jazcash.com/jca/live) is now called JCA TV in game (was JCA Web Relay).
- Chatting while watching on the [live page](https://jazcash.com/jca/live) works now (messages weren't showing up), and if you're signed in with Steam on the site your messages show your latest in-game name (or your Steam name if you've never played) instead of a random one.
- The game hotkeys on the [live page](https://jazcash.com/jca/live) now work without going fullscreen too: click into the game view, then Tab shows the scoreboard and Enter (or T/Y) opens the chat with the other people watching on the site.
- New [Discord](https://discord.com/channels/320733227570429963/1575804072840134858) link at the top of the site, to the JCA channel.
- Hover over a map name anywhere on the [site](https://jazcash.com/jca) (rounds, players, live) to see a picture of the map.
- The maps for [live](https://jazcash.com/jca/live) page notifications are now picked from a searchable list of the server's maps, so a typo can't stop them working.

## 2026-12-04
- Player names on the [site](https://jazcash.com/jca) are shown in the colours you use in game. Your colours show up after you next play on the server.
- Watching the game fullscreen on the [live page](https://jazcash.com/jca/live): Tab shows the scoreboard, and Enter (or T/Y) opens a chat with the other people watching on the site (players in the game don't see it).
- The Live tab on the [site](https://jazcash.com/jca/live) shows a red dot with the number of people playing on the server right now.
- There's a "Sign in with Steam" button at the top right of the [site](https://jazcash.com/jca). It doesn't do anything for players yet.
- The game view on the [live page](https://jazcash.com/jca/live) is sharp in fullscreen, on phones too (it was drawn at a small size and scaled up). The fullscreen button now also exits fullscreen and is easier to hit, Android phones turn to landscape, and on iPhones it fills the window.
- `callvote nextmap` now brings up the map vote, the same as when a game ends, instead of going straight to the next map in the rotation. `callvote restart` is turned off.
- The [live page](https://jazcash.com/jca/live) scoreboard shows each player's country flag, like the in-game one.
- A `callvote map` (or `callvote nextmap`/`restart`) that passes while the end-of-game map vote is running now wins: the vote is cancelled. Before, the map vote's pick loaded anyway.

## 2026-12-03
- The [live page](https://jazcash.com/jca/live) now runs the game itself in your browser instead of the livestream video. It's about a tenth of a second behind the game, and the scoreboard keeps up with it. It still follows the highest-rated player still alive, but you can click the eye next to a player on the scoreboard to watch them, click into the game and use the mouse wheel to step through players, or press Free cam to fly around the map. Click outside the game to go back to following the best player.

## 2026-12-02
- Automatic balancing swaps a pair of players in more lopsided games: when a team is 80% or more favoured, a swap now also goes ahead if it at least halves the gap (95% to 72.5%, say), not only when it gets the game to 67.5%. A 95% game stayed that way because the best swap reached 67.65%.
- Warmup tips: once per game, about 30 seconds before it starts, chat shows a tip about JCA, such as where to read about ratings, `callvote anon` and `callvote vamp`, or how to donate. A different one each game, in turn.
- Livestream: chat stays on screen for 10 seconds after the last message, voice chats (vsay) are muted, the stream no longer cuts out for a moment at map changes, and the LIVE badge moved to the top left in place of the "Following" label.
- The [About page](https://jazcash.com/jca/about) links the JCA thread on the Warfork Discord: please leave feedback there.
- The [live page](https://jazcash.com/jca/live) now has a livestream above the scoreboard while anyone is on the server. It follows the highest-rated player still alive and switches a couple of seconds after they die. The camera is a spectator called JCA TV; it isn't a player and doesn't count towards votes.
- The livestream shows how many people are watching it (top right of the video). The Live page puts the stream and scoreboard side by side on wide screens.
- On the livestream, the team of the player being followed is always green and the enemy team red.
- The livestream now has game sound, on by default, and the player remembers your mute and volume settings. If your browser blocks sound before you've clicked anything on the site, it plays muted until your first click or key press.

## 2026-12-01
- [Round pages](https://jazcash.com/jca/rounds) show each player's rating change to one decimal place (e.g. +0.3), the same as the in-game message, instead of rounding it to a whole number.

- Map ambient sounds are gone: no more background hums, wind, machinery or speaker sounds from the maps. Gameplay sounds like doors, lifts and jump pads are unchanged.
- Automatic balancing messages are clearer: they name everyone being moved ("Swapping X with Y to balance." or "Moving Z to balance.") and end with the new win chance.
- Sections on the [About](https://jazcash.com/jca/about), [Changes](https://jazcash.com/jca/changes) and [Hall of Fame](https://jazcash.com/jca/hall-of-fame) pages can now be linked to directly: hover a heading and click the `#` to copy a link to it.
- Every round with 2+ players a side is now rated, including ones where a team with a 90%+ chance wins. Those used to change nothing, which gave the favourites a reason to sit them out. An expected win still only moves ratings a little.
- Automatic balancing can now swap the same players again in the next round (testing without the 10-round wait).
- Hall of Fame medal announcements in chat show the player's name in their in-game colours.
- Anon mode now hides Steam avatars on the scoreboard too.

## 2026-11-30

- campgrounds is no longer on the server or in the rotation.
- longestyard is out of the map rotation, so it won't come up in the end-of-game map vote. It's still on the server, so `callvote map longestyard` works.
- Timeouts are gone: the `timeout` command and `callvote timeout` no longer work, so nobody can pause the game.
- Automatic balancing swaps a pair of players in lopsided games more often: when a team is 80% or more favoured, a swap now goes ahead if it gets the game to 67.5% or better (it was 60%), so a 97% game no longer stays that way just because no swap could make it 60-40.
- The [About](https://jazcash.com/jca/about) page now explains how skill ratings work (OpenSkill), with links for further reading.
- The map vote now shows 50u1ca1's picture. It was blank for anyone who had played the map, because the map's own files replaced it.
- Teams spawn together again at the start of each round. Giving every player their own spawn point split teams across the map on some maps, like sandboxb5. Instead, anyone telefragged as the countdown starts is now respawned straight away.
- The [About](https://jazcash.com/jca/about) page now shows the server's current name, and suggests a VPN if you're getting worse latency than on ITK EU.
- New [Donate](https://jazcash.com/jca/donate) page: donations go towards server hosting, and if there's enough, new servers in other locations. Donate on Ko-fi by name or anonymously; the page shows the total and recent donations.

## 2026-11-29

- Map screenshots on the site: [the live page](/jca/live) shows the map being played in the background, and on [the maps page](/jca/maps) you can hover over a map's name (the underlined ones) to see it.
- furiousheights, bipbeta2 and bipfinal are no longer on the server, and furiousheights and bipbeta2 are out of the rotation. oxodm14_130 (Furious Heights at 130% scale) stays.
- The end-of-game map vote now shows a picture of every map in the rotation, new screenshots taken for the server. They come in a small pack (about 5MB) that downloads when you join. Before, the vote always showed the Warfork logo: the game's own map pictures don't load in the current version of Warfork.
- [The live page](https://jazcash.com/jca/live) can notify you when people are playing: open "Notify me", set how many players (and which maps, if you like), switch it on and keep the page open in a tab.
- The end-of-game map vote now shows each map's full name (the same as the Name column on [the maps page](https://jazcash.com/jca/maps)), with the map's file name underneath.

## 2026-11-28

- Only rated rounds now count towards your stats on the site and the [Hall of Fame](/jca/hall-of-fame), including past rounds. Vamp rounds, rounds with fewer than 2 players on a team and expected wins (a team given 90% or more that won) still show on the [Rounds page](/jca/rounds) but don't add to anyone's totals or records.
- New vote: `callvote anon <0-3>` hides who is who. `1` shows everyone as "Anonymous" (scoreboard, kill feed, chat and the [live page](/jca/live)) and hides skill and flags, `2` also reveals each player when they die, until the next round, and `3` reveals everyone when the round ends. `0` turns it off. Rounds are still rated.
- When a round comes down to a 1v1, chat now says how much health the winner had left, e.g. "Bob survived with 70HP", coloured red, orange, yellow or green from low to high.
- `callvote map` now works for any map on the server, not just the ones in the rotation. The [Maps page](/jca/maps) lists them all.
- oxodm14_130 (Furious Heights at 130% scale) is now in the rotation.
- New [Hall of Fame](/jca/hall-of-fame) awards: Best LG, RL, EB, GL, PG, RG, MG and GB (highest accuracy, once you've fired that weapon in 100 rounds), Most Playtime, Best Clutch (the biggest round you won as the last one alive on your team, 1v2 or more), Longest Win Streak, Highest Damage in a Round, Most Damage Overall and Most 2-for-1s Overall (Electrobolt shots that kill 2 or more enemies at once). Best Clutch and 2-for-1s only count rounds from today on. Most Mid-air Rockets is now called Most Mid-air Rockets Overall, since it's a lifetime total.

- The server's machine has been upgraded from 2 CPU cores, 2GB of RAM and 500Mbit/s bandwidth to 4 cores, 4GB of RAM and 1Gbit/s. Running low on memory could make the server stutter for a moment and drop players' packets, which may have been some of the lag people reported, and the game server is now also kept from ever being swapped out of memory.
- Fixed teammates killing each other by spawning inside one another at the start of a round, which happened on maps with cramped spawns. Each player now gets their own spawn point on their team's side, and anyone who still gets telefragged during the countdown is respawned.
- Callvotes only count towards map popularity on the [Maps page](/jca/maps) when at least 3 people voted in them, so one or two players can't sway it by passing `callvote map` or `callvote nextmap` over and over.
- campgrounds is back in the rotation, now that teammates no longer spawn on top of each other.
- Map votes are now secret: chat no longer says who voted for which map, only the vote bars show the totals.
- You can chat while the map vote screen is open: press Enter or T to chat (Y for team chat), and the vote screen stays up.
- Map popularity on the [Maps page](/jca/maps) is now evened out for maps with few votes: every map starts at the average and needs several votes to move far from it, so a map offered once or twice no longer shows 0% or 100%.

## 2026-11-27

- Map popularity on the [Maps page](/jca/maps) now also counts callvotes: a passed `callvote map` counts as everyone who had to vote yes voting for that map, and a passed `callvote nextmap` as them all voting against the map being played.
- 56 new maps are in the rotation, which is now 69 maps, including longestyard, q3shw14, overkill, furiousheights, rustgrad, poundtown, goldleaf and more. See the [Maps page](/jca/maps) for the full list. Many are Quake 3 maps that use Quake 3 textures, so if one looks like it has missing textures, let Jazcash know.
- The rating message you get after each rated round now shows the change to one decimal place, e.g. `Rating: 71 (+0.3)`, so small changes no longer show as +0.
- In a 1v1, the uneven-teams chat message no longer tells you to type `callvote rebalance`, since it can't change anything there.
- The server now only has the maps in its rotation. The stock Warfork maps that weren't in it (CTF, bomb, duel and so on) are gone, so the Maps page lists just the 13 that get played. If you've never played wfca1 here before, it's a small one-time download (about 7MB).
- New [Maps page](https://jazcash.com/jca/maps) on the website: every map on the server, its name, whether it's in the rotation, and how popular it is in the end-of-game map vote (the share of votes it gets when it's one of the choices).
- Unrated rounds on the website now say why they weren't rated: vamp was on, the favourite (90%+) won as expected, or a team had fewer than 2 players.

## 2026-11-26

- Map vote: a few seconds after a game ends, you get a menu of 3 maps to pick the next one from, with live vote bars. Most votes wins, and a tie is picked at random. Type `mapvote 1`, `2` or `3` in the console if you closed the menu.
- Teams no longer get reshuffled mid-game. Automatic balancing between rounds only moves players who joined in the last few rounds, plus, if one team is 80% or more favoured, a swap of one pair of players when that brings it to 60% or better. Otherwise the teams stay as they are until someone calls `callvote rebalance`. New games still start fully balanced.
- While vamp is on, the server's name in the server browser ends in " - Vamp".
- The scoreboard shows a country flag next to each name. It's the country on your Steam profile, or your IP's country if your profile doesn't set one. The flag images are a small download the first time you join.
- New Hall of Fame medals are announced in chat at the end of the round: the first time you reach Gold, Silver or Bronze in an award (or a better medal than you've had before).
- Only rounds with at least 2 players on each team change ratings.
- New vote: `callvote vamp <0-100>` turns on lifesteal. You heal by that percentage of the damage you deal to enemies, up to 500 HP. Ammo is infinite while vamp is on, and vamp rounds aren't rated.

## 2026-11-25

- During the countdown, enemies close to each other now block each other. Teammates still pass through each other.

## 2026-11-24

- Joining mid-round now follows a teammate instead of a free camera.
- Teams are automatically rebalanced at each new game, and at the start of a round when the predicted win chances are too far apart.
- Spectators only count towards a vote passing if they actually vote.
- `callvote map` only offers maps that are in the rotation.
- MVP damage and rebalance win chances are shown in yellow.

## 2026-11-23

- Skill ratings: every round updates each player's rating, shown in the scoreboard's Skill column. Player stats and the leaderboard are on jazcash.com/jca.
- Everyone spawns with 300 health and no armour. Regular CA's 100 health and 150 armour works out to 250, so players are a bit tougher than in regular CA.
- MVPs: the player who dealt the most damage on each team in a round gets an MVP, counted on the scoreboard.
- Assists and K/D/A are tracked on the scoreboard, and your stats are kept when you change team or the teams are rebalanced or shuffled.
- Players are ghosts during the round countdown, so nobody gets stuck in anyone at spawn.
- Teams are capped at 8 players. Anyone else waits in a queue and joins as soon as a slot opens, onto the team that keeps the game fairest.
- With automatic teams on, you can still switch team if it makes the game fairer.
- The predicted win chance for each team is shown at the start of every round.
- Handicap isn't allowed: players with one set are moved to spectator.

## 2025-01-01

- The scoreboard's DG/DR (damage given per damage received) is coloured: red below 1, green at 1 or above.
