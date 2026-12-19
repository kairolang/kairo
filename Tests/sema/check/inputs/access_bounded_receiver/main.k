import self::base::{Base}

fn <T derives Base> peek(x: *T) -> i32 { return x->secret + x->open }
fn <T derives Base> call(x: *T) -> i32 { return x->hid() }

class Sub derives Base { }

fn main() -> i32 {
    var s = Sub()
    return peek<Sub>(&s) + call<Sub>(&s)
}
