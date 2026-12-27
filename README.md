# Fort Mox for iPhone

A Magic collection on your phone: scan cards, keep decks and orders, see what everything is worth. It needs no server. It fetches
cards and pictures from Scryfall and prices from Cardmarket's public files, and keeps everything of yours on the phone.

| Folder | What it does |
| --- | --- |
| `web/` | The rules (`src/phone/`), and the pages that are still web pages (React). The rules are: search, values, deck checks, order files. |
| `web/src/native/` | The same rules for native pages: `App/Rules.swift` runs them without a web page, and their Swift types are made from the TypeScript ones. |
| `App/` | The app around them (Swift): camera, downloads, backups, and `Shell.swift`, which answers what the screens ask. |
| `Core/catalog/` | The two databases (C++ and SQL): `catalog.db`, all cards and prices, can be rebuilt (older prices only from price guides you kept); `mine.db` is yours. |
| `Core/recognition/` | The card scanner (C++). |
| `tools/` | The database code on a computer, and `starter.py`, which turns the desktop app's database into a backup for the phone. |

## Trying it on a computer

```
make -C tools SIMDJSON=<folder with simdjson.h and simdjson.cpp>
cd web && npm ci && npm test
FORT_MOX_DB="../build/tools/bridge <catalog.db> <mine.db> ../Core/catalog/sql" npm run dev
```

`build/tools/build_catalog` makes `catalog.db` from Scryfall's and Cardmarket's files.

## From web pages to native ones

Home, Cards, card, Decks, deck, Market and the scanner are native (`App/Pages`, `App/ScanView.swift`; how they look: `App/Design`).
Settings, and adding scans to a deck, are still web pages.

- `Navigator` says which page is open: four tabs with a stack each, and one `Cover` over everything (the scanner or a web page).
- A tab has the bar with the tabs; a page you enter has its own (it says what that holds with `.pageBar`; `App/Pages/FlowBar.swift` draws one bar over all pages, which flows from one shape into the next). Collections, lists and adding cards use the Cards page
  (`CardsScreen`), and `Navigator.target` is where + adds to. A change that can be taken back gives its reverse steps, for `rules.undo`.
- What a page shows is worked out in TypeScript (`web/src/native/pages.ts`), so that Swift only draws it. The Swift types and functions are made
  from `web/src/native/rules.ts` at every build.
- `.reading(id) { ... }` reads what a page shows, and again after every change (`Shell.revision`); a page out of sight waits until you see it.
- A web page is in the one web view, over the native pages. Its links to native pages ask the app to open them (`isNative` in `web/src/phone/shell.ts`).
- Still web pages: Settings (`/settings/...`) and adding scans to a deck (`/scan/add`). When they are native too, `Shell`'s web view, `WebFiles` and all of
  `web/` but `src/phone`, `src/native`, `native`, `dev` and what these use of `src/lib` go.

## Builds

GitHub builds the app. Mac minutes cost money (0.062 USD each after the free ones), so a push only does what it says:

- to `main`: the tests that run on Linux, then the app goes to TestFlight, about 3 minutes;
- to `main` with `[full]` in the commit message: before that, the whole app is checked in a simulator (`App/SimulatorCheck.swift`) with today's cards, about 8 minutes. For new pages, and for changes to the scanner, the data or iOS settings;
- to another branch: only the tests on Linux. `[types]` also checks that the Swift code compiles, 1 minute (`types.yml`); `[pages]` opens every page in the simulator and puts pictures of them in the log, about 7 minutes;
- to another branch with `[touch]`: a test uses the app with a finger (`Touch/TouchCheck.swift`), and a film of it goes in the log, for how things move;
- `[skip ci]` does nothing. GitHub reads the message of the last commit in the push.

Secrets: `ASC_KEY_P8`, `ASC_KEY_ID`, `ASC_ISSUER_ID` (an App Store Connect team key) and `APPLE_TEAM_ID`.
