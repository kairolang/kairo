pub struct Counter {
    var hits: atomic i64 = 0
    var tag:  i32        = 7
}

pub fn bump(c: *Counter) {
    c->hits += 1
}
