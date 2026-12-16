// A builtin type's own `op []` wins over its built-in subscript shape
// (RESOLUTION.md, "A builtin type's declared operator wins"). `op []` must
// be a member (SC055E in an extension). Both builtins here declare their
// own in Lib/builtin: Vector (containers/vector.k, split into `op []` and
// `op []=`) and string (string.k, the character at a byte offset).
//
// string runs: its `op []` is the declared one, a `char` read at a character
// boundary, not a built-in shape. `at` is compiled and linked but never
// called. With `op []` declared, a subscript none of its overloads takes is
// the ordinary overload error, never a silent fall back to the shape (BAD
// below). The BAD check names a line, so code above it keeps its place;
// inputs/patch_builtin.py is what a fixture root would use.

fn at(@inout v: [i32], i: usize) -> i32 {
    v[i] = v[i] + 1                             // a place: `*T` is an lvalue
    return v[i]
}

eval if defined!(BAD) {
    fn bad(v: [i32]) -> i32 { return v["x"] }
}

fn main() -> i32 {
    var s = "abc"
    var b: char = s[1]                          // 'b' = 98
    return (b as i32) - 89                      // 9
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t && mkdir -p %t
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: { %kairo %s --type-check-only -DBAD 2>&1 || true; } | %FileCheck %s --check-prefix=BAD
// BAD: builtin_declared_subscript.k:20:38: error

// Both subscripts call the declared operator; neither is the built-in shape
// EmitIR refuses.
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX-NOT: Internal Compiler Error
// The place is evaluated first, bound once (SequenceLowering).
// CXX: auto && __kairo_ord0 =(v.__kairo_op_set(i));
// CXX-NEXT: (__kairo_ord0 = static_cast<signed int>(static_cast<unsigned int>(v.__kairo_op_get(i)) + static_cast<unsigned int>(1)));
// CXX: char32_t b = s.operator[]((static_cast<decltype(sizeof(0))>(1)));

// REQUIRES: clang
// RUN: %kairo %s -o %t/a.exe --cache-dir %t/cache
// RUN: %t/a.exe; test $? -eq 9
