import helper
import mid

// Two steps from the function with no promise, in two modules.
fn wrapped_twice(x: i32) const -> i32 {
    return mid::wrapped(x)
}

fn through_kept(x: i32) const -> i32 {
    return mid::kept(x)
}

fn kept_pred(x: i32) const -> bool {
    return mid::sq(x) > 0
}

fn wrapped_pred(x: i32) const -> bool {
    return helper::positive(x)
}

fn ask(p: fn (i32) -> bool) -> bool {
    return p(1)
}

fn main() -> i32 {
    var ok = ask(kept_pred) && ask(wrapped_pred) && ask(helper::positive)
    if !ok {
        return 1
    }

    return wrapped_twice(1) + through_kept(1) - 4
}
