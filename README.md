# Fort Mox for iPhone

A Magic collection on your phone: scan cards, keep decks and orders, see what everything is worth. It needs no server. It fetches
cards and pictures from Scryfall and prices from Cardmarket's public files, and keeps everything of yours on the phone.

| Folder | What it does |
| --- | --- |
| `web/` | The screens (React). `src/phone/` holds the rules: search, values, deck checks, order files. |
| `App/` | The app around them (Swift): camera, downloads, backups, and `Shell.swift`, which answers what the screens ask. |
| `Core/catalog/` | The two databases (C++ and SQL): `catalog.db`, all cards and prices, can be rebuilt; `mine.db` is yours. |
| `Core/recognition/` | The card scanner (C++). |
| `tools/` | The database code on a computer, and `starter.py`, which turns the desktop app's database into a backup for the phone. |

## Trying it on a computer

```
make -C tools SIMDJSON=<folder with simdjson.h and simdjson.cpp>
cd web && npm ci && npm test
FORT_MOX_DB="../build/tools/bridge <catalog.db> <mine.db> ../Core/catalog/sql" npm run dev
```

`build/tools/build_catalog` makes `catalog.db` from Scryfall's and Cardmarket's files.

## Builds

GitHub builds every push and runs the whole app in a simulator (`App/SimulatorCheck.swift`): it downloads today's cards, opens every
screen, stops the page while saving, scans drawn cards and restores a backup. Off `main`, pictures of the screens are in its log.
A push to `main` that passes goes to TestFlight.

Secrets: `ASC_KEY_P8`, `ASC_KEY_ID`, `ASC_ISSUER_ID` (an App Store Connect team key) and `APPLE_TEAM_ID`.
