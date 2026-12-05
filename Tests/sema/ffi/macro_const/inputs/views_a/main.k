import f1
import f2

fn main() -> i32 {
    return f1::f1_mode() * 1000 + f1::f1_plus() * 100 + f2::f2_mode() * 10 + (f2::f2_plus() - 10)
}
