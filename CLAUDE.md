# Working on this app

Read `README.md` first: what belongs where, and what a build costs.

## Checking

- Everything that runs on Linux is free, so do it there: `cd web && npx tsc -b && npx oxlint && npm test && npm run build:native`, after `scripts/get-git.sh here` (once) and `make -C tools`
  (see README). Swift can at least be parsed: `swiftc -frontend -parse -enable-bare-slash-regex $(find App Touch -name '*.swift')`.
- Mac minutes cost money. Collect changes, and ask for a Mac once, with the smallest flag that answers the question. Never push to `main`
  without being asked to release: it goes to TestFlight.
- `App/Bar/BarMotion.swift` is the movement as it was approved. To change the code but not the movement, compare the numbers of old and new for every
  pair of bars: the file needs no SwiftUI, so it compiles on Linux.

## Keeping it simple

- One owner. Before you write a rule (a price, a finish, a format, what may be added), look for it in `web/src/lib` and `web/src/phone`. Swift
  shows and asks; it doesn't work things out.
- A choice of a few is a type: a union in TypeScript, an enum in Swift, without a `default` in the `switch`. No plain strings, and no two
  switches that can say something impossible together.
- What goes through steps has its steps written down, in one place (`scan.state`, `Updates.State`, `ScanModel.Stage`, `BarWay`, `BarState.Swipe`).
- Whatever changes several rows is one change (`change([...])`), so that it is done whole or not at all.
- `mine.sql` runs every time the app opens, on phones that already have cards. Tables there only grow; new rules come as triggers.
- What nothing uses goes, in the same commit as its last use. That also holds for the web page that a native one replaces.
- Comments say why, in plain words. What the app says to people is short, and a finish is "Normal", never "Non-foil".
- No private data in here: no real collection, orders or names, also not in tests.
