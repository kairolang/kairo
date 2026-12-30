// Both libraries lie outside the working directory, and -I leads into each.
import x

fn g() -> i32 {
    return x::f()
}
