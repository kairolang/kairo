import self::fin::{Fin}

fn <T: type> peek_t(x: *T) -> i32 { return x->f_ }
fn <T: type> call_t(x: *T) -> i32 { return x->hid() }
fn <T: type> open_t(x: *T) -> i32 { return x->g_ + x->vis() }

fn main() -> i32 {
    var f = Fin()
    return peek_t<Fin>(&f) + call_t<Fin>(&f) + open_t<Fin>(&f) + f.peek() + f.call_hid() + f.ok()
}
