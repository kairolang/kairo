import shapes::{
    Pair,
    Span,
    count,
    first,
}

pub fn spanned(p: *void) -> usize {
    return count(Span<void> { p: p, n: 5 }, ())
}

pub fn paired(p: *void, q: *void) -> Pair<void> {
    var a = Pair<void>((), p)
    a.aim(q)
    return a
}
