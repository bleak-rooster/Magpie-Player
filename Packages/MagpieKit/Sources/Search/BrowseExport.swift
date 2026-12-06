// Round 32 T0 (owner, 2026-12-06): the A–Z index and genre groups moved to `Browse` so the TV can use them without
// Search's Lidarr, Aurral and ListenBrainz weight (PD10). Re-exported here so every phone file that imports Search
// sees them unchanged. `LibraryPager` stays in Search: it uses Search's plan, ranker and deadline (D455).
@_exported import Browse
