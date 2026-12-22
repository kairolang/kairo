// One macro imported by name along two paths, twice over, is one macro.

import na::m!
import again::{m!}
import na::{m!}

fn main() -> i32 {
    return m!() - 1
}
