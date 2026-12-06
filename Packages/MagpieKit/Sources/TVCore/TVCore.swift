// Round 32 T0 (owner, 2026-12-06): the Apple TV's pure rules (D456). Never a writer: TVCore links only MagpieCore,
// NavidromeKit and Browse (PD10, pinned by scripts/check-writes.sh). Re-exports Browse so TV screens get the A–Z
// index and genre groups from one import (the library pager stays in Search, D455).
@_exported import Browse
