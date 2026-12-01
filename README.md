# JCA

The JCA gametype for Warfork is the standard Clan Arena experience with few notable differences:

- Armor is removed, total health is 300. Stock CA's 100 HP + 150 armor is worth 250: Warfork armor takes 66% of each hit and loses 0.66 per point of damage, so each armor point stops exactly one point of damage
- Scoreboard shows total damage dealt, kills, deaths, assists, damage given/taken ratio, MVPs and skill rating. These stay for the whole match: a team change, `callvote rebalance` or `callvote shuffle` no longer resets them
- MVP: at the end of each round, whoever on each team dealt the most damage to enemies that round gets an MVP, so each team has its own MVP (ties all get one), announced in chat
- At the start of each round, chat shows the rating model's predicted win chance for the stronger team, e.g. "Alpha is 60% favoured"
- Automatic balancing: every new game starts with the teams balanced by skill. After that the teams stay together for the whole game: if at the start of a round the predicted win chances are more than 30 points apart (worse than 65% - 35%), only players who joined in the last 3 rounds are moved to even them out, and chat says so. If one team is 80% favoured or more and moving recent joiners can't get it to 67.5% or better, one pair of players swaps teams as well, if that gets it to 67.5% or better. Otherwise nobody is moved and chat suggests `callvote rebalance` (except in a 1v1, where it can't help), which balances everyone. When players leave and the team sizes differ by 2 or more, a recent joiner is moved first if there is one. `g_jca_autobalance` sets the threshold (0 turns automatic balancing off)
- Map vote: when a game ends and the final scoreboard has been up for 5 seconds, everyone on the server (spectators too) gets a menu of 3 random maps from the rotation, never the current one, with a picture of each map, its full name and file name and a live bar showing how many votes each has. Votes are secret: only the totals are shown, nobody is told who voted for what. Enter or T opens chat (Y team chat) without closing the menu. Click one (click another to change your vote), or type `mapvote <1-3>` in the console (`mapvote` on its own reopens the menu). The vote closes after 15 seconds or once everyone has voted; most votes wins, a tie or no votes is picked at random. `callvote map` still works during a game, and takes any map installed on the server, not just the rotation. `g_jca_mapvote 0` turns the vote off, `g_jca_mapvote_time` sets its length, `g_jca_mapvote_delay` the scoreboard time before it, and `g_jca_mapvote_page 0` swaps the page for the stock menu with plain names. Each vote's result is logged, and [jazcash.com/jca/maps](https://jazcash.com/jca/maps) shows every map on the server with its popularity: the share of the votes it got in the votes it was offered in, plus passed `callvote map` (for it) and `callvote nextmap` (against it) votes that at least 3 people voted in. The vote page is in `assets/jca_mapvote_v7.pk3` (a few KB, built by `scripts/build-mapvote-pak.sh`) and the map pictures in `assets/jca_levelshots_v1.pk3` (about 5MB, built by `scripts/build-levelshots-pak.sh`), which players download when they connect
- An assist is any damage dealt to an enemy who dies later in the same round, if you didn't get the kill
- Killer's HP is no longer shown upon your death
- When a round that came down to a 1v1 ends, chat shows the winner's remaining health, e.g. "Bob survived with 70HP", the number coloured red (75 or less), orange (76-150), yellow (151-225) or green (226 and up)
- The scoreboard shows a country flag next to each player's name: the country set on your Steam profile, or your IP's country if your profile doesn't set one (IP geolocation by [DB-IP](https://db-ip.com), flags from [flag-icons](https://github.com/lipis/flag-icons)). jazcash.com works the countries out and writes them to `stats/jca-countries.txt`; the images are in `assets/jca_flags_v2.pk3` (built by `scripts/build-flags.sh`), which players download when they connect
- Players are rated per round and their rating is shown in the scoreboard (Skill column)
- Anyone telefragged as the round countdown starts (on maps with cramped spawns) is respawned straight away
- During the pre-round countdown players pass through each other, so spawn clumps don't block. It ends at "Fight!": collisions come back straight away, except for players standing inside each other, who keep it only until they've moved apart (1.5 seconds at most)
- Players idle for 30 seconds during a round are moved to spectator
- `callvote vamp <0-100>` turns on lifesteal: hitting an enemy heals you by that percentage of the damage dealt (not counting overkill), up to 500 HP (you still spawn with 300), and ammo is infinite. `callvote vamp 0` turns it off. Rounds that start with vamp on aren't rated, and chat says so at the start of each one. It stays on across map changes and turns off when the last player leaves the server. While it's on, the server's name in the server browser ends in " - Vamp"
- `callvote anon <0-3>` hides who is who: with `1` everyone is shown as "Anonymous" (scoreboard, kill feed, chat, the live page) and the avatar, Skill and flag columns are blank, `2` also reveals each player when they die (until the next round), `3` reveals everyone when the round ends. `callvote anon 0` turns it off. You see yourself as Anonymous too. Rounds are still rated and stats still count. It stays on across map changes and turns off when the last player leaves the server. While it's on, the server's name in the server browser ends in " - Anon"
- Spectators only count towards a callvote if they vote: one who doesn't vote isn't added to the number of yes votes needed
- No timeouts: the `timeout` command and `callvote timeout` are both disabled, so nobody can pause the game
- Handicap is disabled: anyone with `handicap` set above 0 is moved to spectator until they type `handicap 0`
- Teams are capped at 8v8, with unlimited spectators. If both teams are full, `join` puts you in a queue and you're added as soon as a slot frees up (type `leavequeue` to leave it)
- You can't pick your team: joiners go to the team with fewer players, or if equal, the one with lower total skill. If players leave and teams end up 2 or more apart, someone is moved between rounds to even them, picking whoever keeps total skill closest. You can still switch sides yourself (`join`, or the team menu) at any time if it makes the teams fairer: it closes a size gap, or keeps sizes within one and brings the predicted win chance at least 1 point closer to 50% (`g_jca_autoteam 0` turns all this off and allows free team choice)

## Player Ratings

Every round updates each player's rating with the Weng-Lin (OpenSkill) Bradley-Terry model. Each player has a skill estimate `mu` and an uncertainty `sigma`, and team strength is the sum of the players' `mu`, so uneven rounds (e.g. 3v2) are handled.

OpenSkill is an open alternative to Microsoft's TrueSkill. Further reading: [OpenSkill](https://openskill.me), [the Weng-Lin paper](https://www.jmlr.org/papers/v12/weng11a.html) it's based on, and [Computing Your Skill](https://www.moserware.com/2010/03/computing-your-skill.html), a friendly explanation of TrueSkill, which works on the same ideas. [jazcash.com/jca/about](https://jazcash.com/jca/about) has a plain-language version of this section.

- A player counts for a round if they're alive on a team when it starts. Leaving mid-round still counts as playing the round.
- Every round is rated, however lopsided. When the favourites win, the change is small, because the result was expected; when they lose, it's big. (Until 2026-12-01 a 90%+ favourite winning changed nothing.)
- Only rounds with at least 2 players on each team at the start (2v2, 2v3 and up) are rated. 1v1 and 1v2 rounds don't change anyone's rating.
- Each round moves ratings at half strength, because single rounds are noisy.
- Draws count as half a win. Rounds ended by a team shuffle/rebalance are ignored.
- Rounds that start with vamp (lifesteal) on aren't rated.
- Rounds with any bot in them aren't rated. Players without a Steam ID aren't rated and count as average players when working out team strength.
- The scoreboard shows the conservative estimate `mu - 3*sigma`, shifted so new players show 0 and scaled by 4. An established average player sits around 80 and only very weak players go negative.
- `callvote rebalance` splits the players into the two teams with the closest total `mu` (team sizes differ by at most one), moving as few players as possible (nobody moves unless the split gets closer), and prints the predicted win chance. `callvote shuffle` is unchanged.
- Players see their new rating and the change in the console after each round, the change to one decimal place (e.g. `Rating: 71 (+0.3)`), so small moves don't show as +0.
- Ratings are saved after every rated round to `ratings/jca.txt` in the server's write directory (e.g. `~/.local/share/warfork-2.1/basewf/`), one line per player: `<steam_id> <mu> <sigma> <rounds> <name>`.

Tuning constants are at the top of `gametypes/jca/ratings.as`.
## Player Stats

Every round the server also appends a line of JSON to `stats/jca-events.jsonl` in the write directory, which jazcash.com reads to show the leaderboard and player profiles at [jazcash.com/jca](https://jazcash.com/jca). The [live page](https://jazcash.com/jca/live) shows the current scoreboard, and its "Notify me" option gives you a browser notification when enough people are playing (optionally only on maps you pick), as long as the page is open in a tab.

- Only rounds played during a match are recorded, not warmup. Like ratings, rounds with bots and players without a Steam ID are skipped.
- Each round records, per player: name, team, kills, deaths, assists, damage dealt and taken, whether they survived or won a clutch (last one alive on their team against 2 or more), rating before and after, who they killed, and per-weapon shots, hits, damage and kills.
- Match start and end are recorded too, with the final score and who was on each team at the end. Players who leave before the end count as having abandoned the match.
- The file is only ever appended to. It is the source of truth: the website's database can be rebuilt from it at any time.
- Only rated rounds count towards a player's stats on the site (totals, maps, weapons, nemesis, match record) and the Hall of Fame. Unrated rounds (vamp, fewer than 2 players a side, and before 2026-12-01 a 90%+ favourite winning) are still logged and shown on the Rounds page.

If you have latency issues that you didn't have on ITK EU, try a VPN. Donations towards server hosting (and, if there's enough, servers in other locations) go through Ko-fi: [jazcash.com/jca/donate](https://jazcash.com/jca/donate) shows the total and recent donations (anyone who donates privately on Ko-fi is listed as Anonymous).

When a round puts a player in the top 3 of a [Hall of Fame](https://jazcash.com/jca/hall-of-fame) award for the first time (or higher than they've been before), the server announces it in chat a second or two after the round ends, with the player's name in their in-game colours (if they're still connected) and the medal in its colour: Gold in yellow, Silver in white, Bronze in orange. jazcash.com works the awards out and writes new medals to `stats/jca-announce.txt`; `gametypes/jca/hof-announce.as` prints them.
