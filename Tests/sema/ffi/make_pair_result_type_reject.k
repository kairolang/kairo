// The result of `cxx::std::make_pair(1, 2)` is a `pair<i32, i32>`, and the
// diagnostic names it so: no trait spelling of the declared return type
// (`__unwrap_reference<...>::type`) reaches the message.

ffi "c++" import "utility"

fn main() -> i32 {
    var n: i32 = cxx::std::make_pair(1 as i32, 2 as i32)
    return n
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only --error-format=basic 2>&1 || true; } | %FileCheck %s --implicit-check-not='type-parameter' --implicit-check-not='__unwrap'
// CHECK: make_pair_result_type_reject.k:[[#]]:[[#]]: error [SC028E]: cannot convert 'pair<i32, i32>' to 'i32'
