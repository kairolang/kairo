// A value moved into the user's own by-value parameter and used again names the
// `const` form of that parameter, at the parameter.

fn size_of_name(input: string) -> usize = input.size()

fn main() -> i32 {
    var s: string = "abc"
    var n = size_of_name(s)
    var m = s.size()
    return 0
}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: by_value_move_names_const_parameter.k:9:13: error [SC052E]: 's' is used after being moved
// CHECK: by_value_move_names_const_parameter.k:8:26: note [I900N]: 's' was moved here, into a by-value parameter
// CHECK: by_value_move_names_const_parameter.k:4:17: note [I900N]: a 'const' parameter borrows its argument: where the function only reads 'input', declare it 'const input'
