# Fort Mox for iPhone

A Magic collection on your phone: scan cards, keep decks and orders, see what everything is worth. It needs no server. It fetches
cards and pictures from Scryfall and prices from Cardmarket's public files, and keeps everything of yours on the phone.

| Folder | What it does |
| --- | --- |
| `web/` | The rules (`src/phone/`), and the pages that are still web pages (React). The rules are: search, values, deck checks, order files. |
| `web/src/native/` | The same rules for native pages: `App/Rules.swift` runs them without a web page, and their Swift types are made from the TypeScript ones. |
| `App/` | The app (Swift): its pages, camera, downloads and backups. |
| `Core/catalog/` | The two databases (C++ and SQL): `catalog.db`, all cards and prices, can be rebuilt (older prices only from price guides you kept); `mine.db` is yours. |
| `Core/recognition/` | The card scanner (C++). |
| `Core/git/` | Talks to the git server that your cloud backup is on (C++, libgit2). What goes in it is up to `web/src/phone/cloud/`. |
| `tools/` | The database and git code on a computer, and `starter.py`, which turns the desktop app's database into a backup for the phone. |

## Trying it on a computer

```
scripts/get-git.sh here
make -C tools SIMDJSON=<folder with simdjson.h and simdjson.cpp>
cd web && npm ci && npm test
FORT_MOX_DB="../build/tools/bridge <catalog.db> <mine.db> ../Core/catalog/sql" npm run dev
```

`build/tools/build_catalog` makes `catalog.db` from Scryfall's and Cardmarket's files.

## How the app is put together

A page asks a rule, draws the answer, and asks another rule when you tap something. In between is nothing that remembers a card,
a deck or a price: the database does that.

| Where | What it decides | What it doesn't |
| --- | --- | --- |
| `App/Pages`, `App/Design` | How it looks, and which page or sheet is open | What a card is worth, what may be in a deck, what happens to a scan |
| `web/src/native/pages/` | What a page shows, one file a page | How it looks |
| `web/src/phone/` | What may change, and how: all steps of a change, or none | Who asked for it |
| `Core/catalog/sql/mine.sql` | What must always be true, as triggers: they also hold for older phones | |

- `web/src/native/rules.ts` lists every rule. Its Swift functions and types are made from it at every build (`web/native/swift.ts`),
  so a rule that changes stops the app from building, not from working.
- `Shell` is what all pages share. `.reading(id) { ... }` reads what a page shows, and again after every change (`Shell.revision`);
  a page out of sight waits until you see it. `Act` does what a button asks, and says what went wrong.
- `Navigator` says which page is open: four tabs with a stack each, and one `Cover` over everything. `Navigator.target` is where + adds to.
- `App/Bar` is the one bar over all pages and the scanner: what it holds (`BarState`, told by each page with `.pageBar`), how it moves (`BarMotion`, only
  numbers), how it is drawn (`FlowBar`), and the finger that swipes back (`BackSwipe`).
- A scan is a row that goes from `new` to `pending` to `added` or `skipped`, and never back. `App/Scanner` makes it and says once what it saw, also what
  it might be when it isn't sure (`scan_guess`); after that only `web/src/phone/scans.ts` changes it. Each belongs to a session. One session is open and gets
  the new scans; it exists as long as it has cards that wait. `sessionPage` shows it, `CheckScreen` fixes what wasn't recognised, `acceptScans` adds it.
- `App/Check` is only in the app that runs in the simulator.

- The cloud backup is a git repository of yours, on any server with SSH. Each phone has its own key. Its text files are written and read by
  `cloud/format.ts`; `cloud/merge.ts` puts two versions together card by card, against the last one that both had; `cloud/cloud.ts` has the
  steps, and `App/Cloud.swift` says when. Orders never go in: a bought card has a hash of its order line (`bought_copy` in `mine.sql`), by which
  an order that is read later finds it. A new kind of line or field that older phones can't keep needs a higher `format`.

Still web pages: Settings (`/settings/...`). They lie over the native pages in one web view (`App/Web`).
When they are native too, `App/Web` can go, and all of `web/` but `src/phone`, `src/native`, `native`, `dev` and what these use of `src/lib`.

## Builds

GitHub builds the app. That is free as long as the repository is public and the build runs on `xcode-27`, but it takes a while, so a push only does what it says:

- to `main`: the tests that run on Linux, then the app goes to TestFlight, about 3 minutes;
- to `main` with `[full]` in the commit message: before that, the whole app is checked in a simulator (`App/Check/SimulatorCheck.swift`) with today's cards, about 8 minutes. For new pages, and for changes to the scanner, the data or iOS settings;
- to another branch: only the tests on Linux. `[types]` also checks that the Swift code compiles, 1 minute (`types.yml`); `[pages]` opens every page in the simulator and puts pictures of them in the log, about 7 minutes;
- to another branch with `[touch]`: a test uses the app with a finger (`Touch/TouchCheck.swift`), and a film of it goes in the log, for how things move. `[pages] [touch]` does both with one build, about 10 minutes;
- `[skip ci]` does nothing. GitHub reads the message of the last commit in the push.

Anyone can read the logs, with their pictures and films, so only made-up data goes in there.

Secrets: `ASC_KEY_P8`, `ASC_KEY_ID`, `ASC_ISSUER_ID` (an App Store Connect team key) and `APPLE_TEAM_ID`.

## Licence

The code is under the MIT licence (`LICENSE`). Fonts, scanner models and libraries are other people's, each with its own licence: see `THIRD-PARTY.md`.

Fort Mox is unofficial Fan Content permitted under the Fan Content Policy. Not approved/endorsed by Wizards. Portions of the materials used are
property of Wizards of the Coast. ©Wizards of the Coast LLC.
