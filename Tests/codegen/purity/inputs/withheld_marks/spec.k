// Written promises over a generic function whose explicit specialization passes
// only through an inferred verdict: called by its arguments, and through
// another generic function.
import helper

fn <T> pick(x: i32) const -> i32 {
    return x
}

fn <> pick<bool>(x: i32) const -> i32 {
    return helper::plain(x)
}

fn direct(x: i32) const -> i32 {
    return pick<bool>(x)
}

fn <T> via(x: i32) const -> i32 {
    return pick<T>(x)
}

fn through(x: i32) const -> i32 {
    return via<bool>(x)
}

// The same for a class nested in a specialized one.
class <T> Outer {
    pub fn Outer(self) { }
    pub class Inner {
        pub fn Inner(self) { }
        @pure pub static fn get(x: i32) -> i32 {
            return x
        }
    }
}

class <> Outer<bool> {
    pub fn Outer(self) { }
    pub class Inner {
        pub fn Inner(self) { }
        @pure pub static fn get(x: i32) -> i32 {
            return helper::plain(x)
        }
    }
}

@pure
fn <T> via_nested(x: i32) -> i32 {
    return Outer<T>::Inner::get(x)
}

@pure
fn through_nested(x: i32) -> i32 {
    return via_nested<bool>(x)
}

// The overload is chosen per instance.
@pure
fn over(const p: u8, x: i32) -> i32 {
    return helper::plain(x)
}

@pure
fn <T> over(const p: T, x: i32) -> i32 {
    return x
}

@pure
fn <T> via_over(const p: T, x: i32) -> i32 {
    return over(p, x)
}

@pure
fn through_over(const p: u8, x: i32) -> i32 {
    return via_over(p, x)
}

fn main() -> i32 {
    var u: u8 = 1
    return direct(1) + through(1) + through_nested(1) + through_over(u, 1) - 8
}
