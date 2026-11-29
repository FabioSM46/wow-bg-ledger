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
character from the same table, so they need no migration. The store carries `schemaVersion`;
`Logic/Schema.lua` holds the shape, the defaults and the migration chain.

## D10 — Own chart toolkit, no LibGraph

Version 0.2 needs only bars, and a bar is a texture sized to its value. LibGraph-2.0 would be
a new dependency in `Libs/`, unverified on interface 16001, for a job a few textures do. Charts
are therefore drawn by `Views/Charts.lua`: horizontal and stacked bars from plain textures, an
axis of thin textures and three labels (min, mid, max from `ChartData.Scale`), `GameTooltip` on
hover, colours from `ns.Colors`. It draws only the rows `Logic/ChartData.lua` builds and knows
nothing about matches. This follows D7 and the "No UI library" rule of `AGENTS.md`; lines
(`CreateLine`, v0.3) are added to the same module when they are needed.
