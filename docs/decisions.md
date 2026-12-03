# Decisions

Each decision has a number, so issues, PRs and code comments can cite it (`D3`). A decision is
changed by adding a new one that supersedes it, never by rewriting the old one.

## D1 — Target client: WoW Forever, interface 16001

The addon targets World of Warcraft: Forever (client 1.60.x, TOC `## Interface: 16001`). APIs
that exist in retail are not assumed to exist there: each one is verified in game.

## D2 — Name: BG Ledger

Addon folder `BGLedger`, slash command `/bgl`, repository `wow-bg-ledger`.

## D3 — Marks are derived from the result

Marks are not read from the bags: they follow from the result of the match.

| Result     | Marks |
| ---------- | ----- |
| Win        | 3     |
| Draw       | 1     |
| Loss       | 1     |
| Left early | 0     |

The values are the defaults and can be changed in the settings.

## D4 — Draws and early leaves are recorded

Every match ends with one of four results: win, loss, draw, left early. Rejoining the same
battleground after a disconnect, a crash or a `/reload` continues the same record.

## D5 — Winrate counts every result

Winrate = wins / (wins + losses + draws + early leaves). Draws and early leaves are also shown
on their own, and a setting can exclude them from the winrate.

## D6 — Honor is read from the currency

Superseded by D11.

On WoW Forever honor is a currency. The honor earned in a match is the difference of that
currency before and after the match.

## D7 — Views: chat first, then a window with charts

Version 0.1 shows the data with `/bgl` in chat. The window, with numbers and charts, comes in
0.2; charts over time in 0.3 (`ROADMAP.md`). Charts are drawn by our own small module unless an
existing library is proven to work on WoW Forever and is maintained.

## D8 — Pipeline ported from wow-don

Issues, skills, CI, DeepSeek review, labeller, iteration lifecycle and release come from
wow-don, adapted to a Lua addon: the gates are luacheck, StyLua and busted, and a release is a
zip with a single `BGLedger/` folder.

## D9 — One account-wide store, matches kept per character

The addon saves a single account-wide `BGLedgerDB` (`## SavedVariables`, not
`SavedVariablesPerCharacter`). Matches are kept per character under `chars["Name-Realm"]`
(`Schema.CharKey`), next to the account-wide `settings`. A client that reports no realm name
(WoW Forever: `GetRealmName()` returns `""`, issue #37) keys the character by its name alone;
`ns.CurrentCharKey()` in `Core.lua` is the one place that reads the name and the realm. Account-wide totals (v0.4) read every
character from the same table through `Logic/Account.lua` (`Account.Scope`), so they need no migration. The store carries `schemaVersion`;
`Logic/Schema.lua` holds the shape, the defaults and the migration chain.

## D10 — Own chart toolkit, no LibGraph

Version 0.2 needs only bars, and a bar is a texture sized to its value. LibGraph-2.0 would be
a new dependency in `Libs/`, unverified on interface 16001, for a job a few textures do. Charts
are therefore drawn by `Views/Charts.lua`: horizontal and stacked bars from plain textures, an
axis of thin textures and three labels (min, mid, max from `ChartData.Scale`), `GameTooltip` on
hover, colours from `ns.Colors`. It draws only the rows `Logic/ChartData.lua` builds and knows
nothing about matches. This follows D7 and the "No UI library" rule of `AGENTS.md`; lines
(`CreateLine`, v0.3) are added to the same module when they are needed.

## D11 — Honor comes from the game

Supersedes D6. The addon never computes an honor number the game already reports. Amended by
issue #89: per match, the honor the game credited (the currency difference) comes first and the
scoreboard value is the fallback. Amended by issue #105: the scoreboard value is also a floor,
so a currency difference cut short by the honor cap is not shown.

- **Per match**, the honor is the honor the game credited for the match: the difference of the
  honor currency, `honorAfter - honorBefore` (`Stats.HonorDelta`), read within the settle window
  after the end of the match (`Tracker.HONOR_WINDOW`). The scoreboard column does not hold all
  of it: on WoW Forever three Arathi Basin losses showed 391, 443 and 626 in the column while
  the currency rose 471, 523 and 706, exactly 80 more each time, the extra arriving within the
  settle window with no turn-in in between. The column leaves out an end-of-match bonus.
- A mark turn-in no longer contaminates the difference: since issue #86 its `QUEST_COMPLETE`
  stops the settle window, so a turn-in's honor is recorded with the turn-in, not with the
  match. Known residue, accepted: a match recorded before #86 can still carry a turn-in's honor
  in its currency difference. Raw facts are not rewritten, so that match keeps it.
- **The fallback** is the scoreboard's own Honor value for the player's row, stored as
  `score.honorGained` (`C_PvP.GetScoreInfo(i).honorGained`, or the fifth return of
  `GetBattlefieldScore(i)` when only that reader exists, or when `C_PvP.GetScoreInfo` finds the
  row but reports no number for it and the `GetBattlefieldScore` row at the same index has the
  player's base name). A missing or non-numeric value stays `nil`, never `0`. Schema v3 records it; older matches keep no value, since their scoreboard is
  gone.
- `Stats.MatchHonor` returns the larger of the currency difference (when both readings are
  numbers and the difference is not negative) and `score.honorGained` (when it is a number);
  either one alone when the other is unknown, `nil` when neither is known. The scoreboard
  leaves out the end-of-match bonus, so it is a lower bound of the match's honor and the
  currency difference normally wins. A difference below it was cut short by something
  outside the match (issue #105): the **honor cap** (25000 on WoW Forever, the currency's
  `maxQuantity`), seen in game as a match that reached the cap mid-match (currency +211,
  scoreboard 294) and one that started on it (currency +0, scoreboard 497), or a spend inside
  the settle window. When the difference is unusable (a currency missing on the client, or a
  net-negative difference: a reset, or a spend larger than the honor earned), the scoreboard
  value alone is used. Accepted residue: at the cap, or after a spend, without a scoreboard value
  the understated difference is still shown, and the scoreboard value misses the bonus. A
  match left early is closed without a scoreboard line
  (`Session.OnQueueSlotGone` stores no `score`), so its honor is its currency difference under
  either order. Both raw values stay recorded,
  so the change of order needed no migration: only the derived value changed. Every view
  (History, Summary, Charts, `/bgl`, trends, records, projections) shows `Stats.MatchHonor`, so
  they all agree.
- **The total** shown as "Honor now" (`/bgl`, the Summary tab) is the game's currency value
  (1792, read by `Tracker.ReadHonor`), never a sum computed by the addon; `-` when the game
  reports none. The per-period "honor" sums are still sums of the per-match values.
- **What a match's honor means.** The scoreboard column was first taken to be what the game
  credits to the match.
  One possibility was that a client's column counts only the battleground's bonus honor (result
  and objectives) and leaves out honorable-kill honor, which the currency difference includes;
  a match recorded after D11 would then show less honor than the currency difference. Checked
  in game on WoW Forever and ruled out: for an Alterac Valley match with 25 honorable kills the
  column read 278 and the currency went from 10934 to 11212 (difference 278), so on this client
  the column includes honorable-kill honor and, on that match, both measures agreed. They do not
  always agree: the Arathi Basin losses above credited 80 more than the column showed, which is
  why the currency difference, the honor the game actually credited, comes first.

## D12 — Own minimap button, no LibDBIcon

One small round button on the minimap edge opens and closes the window. LibDataBroker and
LibDBIcon would be two new dependencies in `Libs/`, unverified on interface 16001, for a job one
unnamed `Button` and three textures do. The button is therefore drawn by
`Views/MinimapButton.lua`: an icon from the game's own textures (no file in `Media/`), the
usual tracking border, a tooltip with the recording state and the hints. Its placement (angle
to offset on a round minimap or on the edge of a square or partly square one, as
`GetMinimapShape()` reports it for minimap-reshaping UI addons; cursor to angle while
dragging) is the pure `Logic/MinimapPosition.lua`. Its angle and `/bgl minimap`'s hidden flag
are saved in `settings.minimap` (schema v4). No launcher bar, no right-click menu. This follows
D10 and the "No UI library" rule of `AGENTS.md`.

## D13 — The minimap button has a global frame name

The minimap button of D12 is created as `BGLedgerMinimapButton`, the one global frame name the
addon creates, as a deliberate exception to the "No global leaks" rule of `AGENTS.md`. Minimap
button collectors (EllesmereUIMinimap's button group, MinimapButtonBag-style addons) gather
only children of `Minimap` that are `Button`s with a global name that does not end in digits
and are at least 20 px wide; an unnamed button stays alone on the minimap edge. The name is
only a frame name: no Lua code of the addon reads or writes that global, which is why
`.luacheckrc` does not list it. The button is created when `Views/MinimapButton.lua` loads, so
a collector that scans at login finds it, and the saved angle and hidden flag are applied on
the addon's `ADDON_LOADED`. Once a collector reparents the button, the collector owns its
position: the button re-places itself (on `PLAYER_ENTERING_WORLD`, on a minimap resize) and
lets a drag move it and save an angle only while its parent is `Minimap`. That re-placement
never shows or hides the button; only the saved flag on `ADDON_LOADED` and `/bgl minimap` do,
so a button another addon hid stays hidden. Ownership is read from the parent alone: a
collector that leaves the parent as `Minimap` and only re-anchors the button would see it
moved back after a loading screen. The targeted collectors reparent. Click, tooltip and
`/bgl minimap` work in both cases.

## D14 — Licence: MIT

The addon is distributed under the MIT License, held by `FabioSM46`. `LICENSE` ships inside the
release zip.

## D15 — The window's controls: own widgets and an own dropdown list

Every choice in the window used to be a cycle button: one click showed the next value, a right
click the previous one, and nothing on screen said which values existed or that a right click
did anything. The window now uses three controls, all in `Views/Widgets.lua` and
`Views/Menu.lua`, made of plain frames, textures and font strings (the "No UI library" rule of
`AGENTS.md`, D10, D12):

- **A dropdown** where the choices are many or change with the data (the map, result and
  period filters, the honor target, the reputation faction): a click opens the list of every
  choice with the current one marked, a click on a line picks it, a click anywhere else closes
  it. It is our own list and not the game's `UIDropDownMenu`, which is deprecated in modern
  clients and unverified on interface 16001.
- **A row of joined buttons** where the choices are few and fixed (the scope, the chart of the
  Maps and Trends tabs, the Trends period, the export format): every choice is visible at once
  and the selected one is filled.
- **Tabs**, underlined when selected, in the order a first look needs them: Overview (the
  `summary` key, the default tab), History, Maps (the `charts` key), Trends, Goals. The keys
  stored in `settings.window.tab` do not change, so no migration is needed.

The filter bar shows only the filters the selected tab follows (`Window.RegisterTab`'s
`opts.filters`): a control that does nothing on a tab is hidden there, not explained by a note.
No arrow glyph or arrow texture is assumed to exist on the client: the caret of a dropdown and
of the sorted column is drawn from one-pixel textures.
