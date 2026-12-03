import lib::*

fn pick(n: i32) -> i32 {
    if n > 0 {
        return n
    }

    fail_here!("from an imported macro")
}

fn main() -> i32 {
    return pick(1) + pick(0)
}
