# BG Ledger

A World of Warcraft: Forever addon that keeps a permanent record of your battlegrounds: games
played, wins, losses, draws and early leaves, honor, marks, and statistics and charts over time.

- Client: WoW Forever 1.60.x (`## Interface: 16001`)
- Slash command: `/bgl`

## Status

Version 0.7.0: every battleground is recorded automatically (result, honor, marks, reputation,
your scoreboard line, the Season PvP rank points) and shown in `/bgl` and in a window with an
overview, the match history, per-map charts, trends, goals and the PvP rank (which
battleground gives the most rank points, and when the next rank is reached), per character or
for the whole account; mark
turn-ins are recorded too, and
the history can be exported as CSV or JSON. See [ROADMAP.md](ROADMAP.md) for what each version
covers.

### Known limitations

- A **draw** has not been seen in game yet: the value the client reports for it is unverified,
  so a draw may be recorded with the wrong result.
- A `/reload` **inside a battleground that has already ended** is unverified: the match may not
  be told apart from a new one on the same map. A `/reload` or a rejoin during a match is meant
  to continue the same entry; that is not verified in game yet either.
- Without an instance ID on WoW Forever, a match whose end the addon never saw (a crash or a
  disconnect right at the end) is continued by the next match on the same map.

## Install

Once a release exists: download `BGLedger-<version>.zip` from the
[Releases](https://github.com/FabioSM46/wow-bg-ledger/releases) page and extract it into
`World of Warcraft/_forever_/Interface/AddOns`, so that you get `AddOns/BGLedger/BGLedger.toc`.
Addon managers that install from a GitHub link can use this repository's URL.

## Development

The repository root is the addon folder. To try your changes in game, link it into the client
as `Interface/AddOns/BGLedger` and `/reload`.

### Requirements

| Tool | Version | Needed for |
| ----- | ------------------------------- | ------------------ |
| Lua   | 5.1 (the version the game embeds) | `busted` |
| luarocks | any recent one               | installing `luacheck` and `busted` |
| luacheck | 1.2.0                        | lint |
| busted | 2.3.0                          | unit tests |
| StyLua | 2.6.0                          | formatting |
| gh    | 2.18.0 or later                 | pipeline scripts |
| jq    | any recent one                  | pipeline scripts, `scripts/test/` |
| python3 | 3.12 recommended              | DeepSeek reviewer tests |

On Ubuntu/Debian:

```bash
sudo apt install lua5.1 liblua5.1-0-dev luarocks
luarocks --lua-version=5.1 --local install luacheck 1.2.0
luarocks --lua-version=5.1 --local install busted 2.3.0
# StyLua: download the 2.6.0 binary from its GitHub releases and put it on PATH
```

### Gates

```bash
luacheck .
stylua --check .
busted
```

CI runs the same commands with the same versions (`.github/workflows/ci.yml`).

### Workflow

The integration branch is `develop` (the default branch); `main` receives only releases. Work
goes issue → PR against `develop` → CI and automated DeepSeek review → merge. The rules for AI
agents and the pipeline details are in [AGENTS.md](AGENTS.md).

## Release

A `v<version>` tag on a `main` commit starts `.github/workflows/release.yml`, which builds
`BGLedger-<version>.zip` and attaches it to a draft GitHub release. The tag must match the
`## Version:` line of `BGLedger.toc`. The draft is published after checking it; the whole
procedure is in `AGENTS.md`, "Release".

## Documentation

- [Roadmap](ROADMAP.md)
- [Decisions](docs/decisions.md)
- [Rules for contributors and agents](AGENTS.md)

## Notes

World of Warcraft is a trademark of Blizzard Entertainment. BG Ledger is an independent project,
neither affiliated with nor endorsed by Blizzard.

## Licence

BG Ledger is distributed under the [MIT License](LICENSE).
