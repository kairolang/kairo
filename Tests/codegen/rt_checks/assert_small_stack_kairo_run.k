// A failed `assert` with a run time message ends the program as it should on
// a 4 KiB stack. Bound at load: lazy binding takes more stack than the
// failure does.
//
// --- lit wiring -----------------------------------------------------------
// REQUIRES: run-x86_64-linux-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s %S/inputs/small_stack_assert.c --target=x86_64-linux-gnu -O2 --linker-arg=-z --linker-arg=now -o %t.d/app
// RUN: %t.d/app > %t.d/out 2>&1; test $? -eq 134
// RUN: %FileCheck %s < %t.d/out

fn say(n: i32) -> string {
    return f"value was {n}"
}

ffi "c" fn run_boom_on(bytes: usize)

@export("boom")
ffi "c" fn boom() {
    var n = 3
    assert n == 4, say(n)
}

fn main() -> i32 {
    run_boom_on(4096)
    return 0
}

// CHECK: assert n == 4: value was 3
