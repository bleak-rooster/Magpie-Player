/// The seeded randomness of the rules over similar songs (Round 41 A1, D602): mulberry32, a 32-bit generator the web
/// player steps bit for bit. `random32.json` holds its numbers.
struct Random32 {
    private var state: UInt32

    init(seed: UInt32) { state = seed }

    mutating func next() -> UInt32 {
        state = state &+ 0x6D2B_79F5
        var t = (state ^ (state >> 15)) &* (state | 1)
        t ^= t &+ ((t ^ (t >> 7)) &* (t | 61))
        return t ^ (t >> 14)
    }

    /// 0 up to `bound` (above 0); always takes one number, so later draws don't depend on it.
    mutating func below(_ bound: Int) -> Int { Int(next() % UInt32(clamping: max(1, bound))) }
}
