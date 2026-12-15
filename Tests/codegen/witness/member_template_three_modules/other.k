// Imported by use_member.k: the same member template on another receiver, with
// the same argument of its own.

import order::Holder

fn same(a: *const i64) -> i64 {
    return *a
}

pub fn smallest() -> i64 {
    var w: [i64]  = [5, 4, 6]
    var t: [i64;] = w
    var h         = Holder<i64>(t)
    h.sort_key(same)
    return w[0]
}
