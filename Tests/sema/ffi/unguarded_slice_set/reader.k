// Corpus for plain_first.k and clock_first.k: reaches the record only
// through clock.k.
import clock

pub fn total() -> i64 {
    var ts: clock::Timespec
    unsafe clock::fill(unsafe &ts)
    return ts.tv_sec + ts.tv_nsec
}
