# BG Ledger — Roadmap

A World of Warcraft: Forever addon that keeps a permanent record of your battlegrounds: games played, wins and losses, honor, and marks.

- Client: WoW Forever 1.60.x, TOC `## Interface: 16001`
- Addon folder: `BGLedger`
- Slash command: `/bgl`

## Game facts (WoW Forever)

Battlegrounds (source: https://www.wowhead.com/forever/zones/battlegrounds):

| Battleground       | Level   | Players |
|--------------------|---------|---------|
| Alterac Valley     | 20 – 60 | 40v40   |
| Arathi Basin       | 20 – 60 | 15v15   |
| Darkspear Islands  | 30 – 60 | 15v15   |
| Warsong Gulch      | 10 – 60 | 10v10   |
| Battle for Gilneas | n/a     | n/a (no data yet on Wowhead) |

- Honor is a currency
- Marks per result: win 3, draw 1, loss 1, left early 0
- Winrate = wins / (wins + losses + draws + early leaves); draws and early leaves are also shown separately. A toggle can exclude them from the winrate.

## v0.1 — Match log

Goal: every battleground is recorded automatically, and `/bgl` prints a summary in chat.

- [x] Detect the end of a match and record one entry per battleground:
  - map, date and time, duration, faction, character (name + realm)
  - result: win, loss, draw, or left early (left before the match ended); win and loss are
    verified in game, draw and left early are not yet (see "Match detection" below)
- [x] Honor earned in the match: the scoreboard's Honor value for your row, with the currency
  difference before and after only as a fallback; your honor total is the game's own (D11)
- [x] Marks earned, derived from the result: defaults win 3, draw 1, loss 1, left early 0, configurable
- [ ] Find out how the client reports the end of a match and a draw (see "Match detection" below)
- [ ] Rejoining the same battleground (after a disconnect, crash or `/reload`) continues the same entry instead of creating a new one
- [x] Your own scoreboard line at the end: killing blows, honorable kills, deaths
- [x] Persist everything in SavedVariables, per character
- [x] `/bgl`: summary in chat
  - totals: games, W/L, winrate, honor, marks
  - winrate per map
  - periods: today, this week, all time

### Match detection

To be verified in game with a debug mode (`/bgl debug`) that logs the raw events and values:

- Match start: `UPDATE_BATTLEFIELD_STATUS` with status `active`, plus `PLAYER_ENTERING_WORLD` in a battleground instance
- Match end: `GetBattlefieldWinner()` stops returning `nil` (expected `0` = Horde, `1` = Alliance; check what a draw returns), usually together with the final scoreboard (`UPDATE_BATTLEFIELD_SCORE`)
- Left early: we leave the instance while the match is active and no winner was set
- Same match after a rejoin: compare the map and, if the client ever exposes one, the battleground instance ID from `GetBattlefieldStatus` with the open entry (on WoW Forever the third return is `0`, see "Verified in game"); an open entry is closed as "left early" only when the queue slot no longer shows that match as active (not on a simple disconnect)
- Duration: `GetBattlefieldInstanceRunTime()` if available, otherwise our own timer

#### Verified in game

Observed on the WoW Forever client (interface 16001) with `/bgl debug dump`, in and after
Alterac Valley matches:

- `GetRealmName()` returns an empty string. The realm is read from the second return of
  `UnitFullName("player")` instead (issue #37); with no realm at all, a character is keyed by its
  name alone.
- `IsInInstance()` returns `true, "pvp"` inside a battleground and `false, "none"` outside.
- `GetBattlefieldStatus(1)` returns `"active", "<map name>", 0` during a match: the map name is
  reliable, but the third return is `0`, not an instance ID. Rejoin detection falls back to the
  map alone (the provisional rule in `Logic/Session.lua`). Limitation: with the map alone, two
  matches on the same map cannot be told apart, so the open entry is matched by map plus the
  queue slot state, never proven to be the same match. A new entry is never opened inside a
  battleground that already has a winner (issue #43).
- `GetBattlefieldWinner()` returns `nil` during the match and `1` after an Alliance win, so `1` =
  Alliance as expected, and `0` after a Horde win, so `0` = Horde. The value for a draw is still
  unknown. `Logic/Result.lua` maps the winner through an explicit table (`0` Horde, `1` Alliance;
  any other non-nil value is a draw), never by truthiness: `0` is truthy in Lua. If a draw also returned `0`, a draw
  and a Horde win could not be told apart from the winner value alone, and draw detection would
  need another signal (for example the final score or a system message).
- `GetBattlefieldInstanceRunTime()` returns milliseconds inside the instance (for example
  `852405` near the end of a 14-minute match) and `0` outside it.
- Honor is currency **1792** ("Honor Points", `maxQuantity` 25000) through
  `C_CurrencyInfo.GetCurrencyInfo`; IDs 392 and 1901 return nothing and `GetHonorCurrency` does
  not exist. `GetPVPSessionStats` and `GetPVPLifetimeStats` exist.
- `GetNumBattlefieldScores()` returns every row (80 in Alterac Valley). `C_PvP.GetScoreInfo(i)`
  exists and returns a table with `name`, `guid`, `killingBlows`, `honorableKills` and `deaths`;
  the own row is found by `guid == UnitGUID("player")` (`Player-<server>-<hex>` on both sides,
  issue #39). `GetBattlefieldScore(i)` also exists, with name, killing blows, honorable kills and
  deaths as its first four returns and the honor column as its fifth (`(name, 11, 38, 5, 400, …)`).
  Not verified yet: that `C_PvP.GetScoreInfo(i).honorGained` exists on 16001 and equals the
  scoreboard's Honor column (issue #45).
- `CreateLine` and `CreateTexture` exist on a plain `Frame`, so the line charts of v0.3 can use
  real lines.
- Every event the addon registers exists on this client.

## v0.2 — Window

- [ ] Window with the match history (sortable table)
- [ ] Summary panel with the same numbers as `/bgl`
- [ ] Filters: map, result, period
- [ ] Charts tab, first charts (they only need the v0.1 data):
  - winrate per map: horizontal bars
  - W/L per map: stacked bars (wins and losses side by side)
  - honor and marks per map: bars
- [ ] Small chart toolkit inside the addon (see "Charts" below)

## v0.3 — Stats over time

- [ ] Trend per day and per week (games, winrate, honor, marks)
- [ ] Recent winrate (last N games)
- [ ] Win and loss streaks
- [ ] Records: best match, longest/shortest game, most honor in one game
- [ ] Time charts in the Charts tab:
  - winrate over time: line, with a rolling average (e.g. last 20 games)
  - games per day/week: bars, split into wins and losses
  - honor and marks per day/week: bars, plus cumulative line
  - recent form: strip of the last N results (green = win, red = loss)
- [ ] Period selector for the charts: last 7 days, 30 days, season, all time

## Charts

WoW has no built-in chart widget, so the addon draws its own:

- Bars: plain textures sized to the value (`CreateTexture`)
- Lines: `CreateLine` segments between data points, if the WoW Forever client supports it; fallback to small rotated textures or dots
- Axes, grid and labels: thin textures + font strings, min/max/mid labels only
- Tooltip on hover over a bar or point with the exact numbers
- Colors: faction colors for the overall look, green/red for win/loss
- Keep it in one module (`Charts.lua`) with a tiny API, e.g. `Charts.Bars(parent, data, opts)` and `Charts.Line(parent, series, opts)`, so every chart in the window reuses it
- Evaluate existing libraries first (e.g. LibGraph-2.0) and use one only if it works on WoW Forever and is maintained; otherwise write our own

## v0.4 — Account-wide

- [ ] Totals across all characters, alongside the per-character ones
- [ ] Switch between a single character and the whole account in `/bgl` and in the window

## v0.5 — Data export

- [ ] Export the history as CSV or JSON, for analysis outside the game

## Open questions

- What does `GetBattlefieldWinner()` return for a draw on WoW Forever? Verify with `/bgl debug`.
- Does `GetBattlefieldWinner()` stay non-nil inside a finished battleground after a `/reload`?
  A finished battleground is told from a new one on the same map by the winner alone (issue
  #43), and a new entry also needs an active queue slot. Back-to-back Alterac Valley matches
  95 s apart are now both recorded (checked in game); the `/reload` case is still unchecked.
- Without an instance ID, an open match whose end the addon never saw (for example a crash or
  disconnect right at the end) is continued by the next match on the same map, which then
  overwrites it. How often does that happen in practice? (Back-to-back matches whose end was
  seen are recorded separately, checked 95 s apart.)
- Mark turn-ins (issue #69 depends on these; probe with `/bgl debug dump` and a turn-in with
  `/bgl debug` on, issue #68): turning in 3 marks reportedly gives 75 honor and 100 reputation
  with the battleground's faction.
  - Are the mark item IDs 20560 (Alterac Valley), 20558 (Warsong Gulch) and 20559 (Arathi
    Basin), and which item is the Darkspear Islands mark, if there is one?
  - Which reputation API answers (`C_Reputation.GetFactionDataByID` or
    `GetFactionInfoByID`), what are the faction IDs (730, 729, 890, 889, 509, 510 expected) and
    which faction is the Darkspear Islands one?
  - Does `QUEST_TURNED_IN` fire, with which arguments (quest ID, XP, money), and are the mark
    count and the honor already updated when it fires, or only at a later `BAG_UPDATE_DELAYED`
    / `CURRENCY_DISPLAY_UPDATE`? Does `CHAT_MSG_COMBAT_FACTION_CHANGE` name the faction and
    the amount?

Answered in game (see "Verified in game" above): there is no usable instance ID in
`GetBattlefieldStatus`, honor is currency 1792, `CreateLine` is supported, `0` = Horde, and the
own scoreboard row is identified by its GUID, and the scoreboard's Honor column equals the
currency difference for the match (D11).
