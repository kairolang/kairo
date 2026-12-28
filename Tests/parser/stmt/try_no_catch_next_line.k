// A 'try' block with no arm is one error at the 'try'. The parser looks past the line
// break for a 'catch' only, so the statement on the next line is parsed on its own.

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s

fn no_arm() -> i32 {
    try { }

    var after: i32 = 4
    return after
}

// CHECK-NOT: error
// CHECK: try_no_catch_next_line.k:7:5: error [S059E]: expected at least one 'catch' arm after 'try' block
// CHECK-NOT: error
