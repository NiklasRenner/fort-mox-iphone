# Fort Mox iPhone test

A throwaway app that answers one question: can an iPhone app be built on GitHub's Macs and installed without owning a Mac?
It holds the C++ scanner library (`Core/recognition`) and runs each scan step on a drawn card, with times.

`.github/workflows/build.yml` builds it, runs it in a simulator and, once the signing secrets exist, signs it.

Secrets: `ASC_KEY_P8`, `ASC_KEY_ID`, `ASC_ISSUER_ID` (an App Store Connect team key) and `APPLE_TEAM_ID`.
