// Corpus for clock_first.k: plain.k under a name kfmt sorts after
// reader, so the guarded set is indexed first.
ffi "c++" import "plain.h" as c

pub fn one() -> i32 {
    return c::plain_one()
}
