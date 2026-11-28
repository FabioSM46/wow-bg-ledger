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

- [ ] Detect the end of a match and record one entry per battleground:
  - map, date and time, duration, faction, character (name + realm)
  - result: win, loss, draw, or left early (left before the match ended)
- [ ] Honor earned in the match: difference in the honor currency before and after
- [ ] Marks earned, derived from the result: defaults win 3, draw 1, loss 1, left early 0, configurable
- [ ] Find out how the client reports the end of a match and a draw (see "Match detection" below)
- [ ] Rejoining the same battleground (after a disconnect, crash or `/reload`) continues the same entry instead of creating a new one
- [ ] Your own scoreboard line at the end: killing blows, honorable kills, deaths
- [ ] Persist everything in SavedVariables, per character
- [ ] `/bgl`: summary in chat
  - totals: games, W/L, winrate, honor, marks
  - winrate per map
  - periods: today, this week, all time

### Match detection

To be verified in game with a debug mode (`/bgl debug`) that logs the raw events and values:

- Match start: `UPDATE_BATTLEFIELD_STATUS` with status `active`, plus `PLAYER_ENTERING_WORLD` in a battleground instance
- Match end: `GetBattlefieldWinner()` stops returning `nil` (expected `0` = Horde, `1` = Alliance; check what a draw returns), usually together with the final scoreboard (`UPDATE_BATTLEFIELD_SCORE`)
- Left early: we leave the instance while the match is active and no winner was set
- Same match after a rejoin: compare the battleground instance ID (from `GetBattlefieldStatus`) and the map with the open entry; an open entry is closed as "left early" only when the queue slot no longer shows that match as active (not on a simple disconnect)
- Duration: `GetBattlefieldInstanceRunTime()` if available, otherwise our own timer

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
- Does `GetBattlefieldStatus` return a usable instance ID for rejoin detection?
- Currency ID of honor on WoW Forever (for `C_CurrencyInfo.GetCurrencyInfo`).
- Does the WoW Forever client support `CreateLine` (needed for line charts)?
