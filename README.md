# Fort Mox for iPhone

A Magic collection on your phone: scan cards, keep decks and orders, see what everything is worth. It needs no server. It fetches
cards and pictures from Scryfall and prices from Cardmarket's public files, and keeps everything of yours on the phone.

| Folder | What it does |
| --- | --- |
| `web/` | The screens (React). `src/phone/` holds the rules: search, values, deck checks, order files. |
| `web/src/native/` | The same rules for native pages: `App/Rules.swift` runs them without a web page, and their Swift types are made from the TypeScript ones. |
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

GitHub builds every push and runs the app in a simulator (`App/SimulatorCheck.swift`) with today's cards. Mac minutes are scarce, so:

- a push to another branch opens every page and asks the rules, about 3 minutes; pictures of the pages are in its log;
- "Run workflow" on a branch, and every push to `main`, also scans drawn cards, stops the page while saving and restores a backup;
- a push to `main` that passes goes to TestFlight; `[skip ci]` in a commit message builds nothing.

Secrets: `ASC_KEY_P8`, `ASC_KEY_ID`, `ASC_ISSUER_ID` (an App Store Connect team key) and `APPLE_TEAM_ID`.
