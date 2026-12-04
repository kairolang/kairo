// helpers::crash_with comes in through a wildcard import. crash!, todo! and
// unreachable! still call the builtin crash_with: no ambiguity with the
// imported one, and the path still ends at the macro.

import helpers::*
import std::io::println

fn stop(n: i32) -> i32 {
    if n == 0 {
        crash!("crash beside a wildcard import")
    }

    if n == 1 {
        todo!("todo beside a wildcard import")
    }

    unreachable!("unreachable beside a wildcard import")
}

fn main() -> i32 {
    var which: i32 = 2
    eval if defined!(CRASH) {
        which = 0
    }

    eval if defined!(TODO) {
        which = 1
    }

    println(f"twice {twice(which)}")
    println(f"not reached {stop(which)}")
    return 0
}
