// A generic call's result carries the const its type parameter was deduced
// with: `to_vector(arr[0..])` reads the range as `[const i32;]`, so E is
// `const i32` and the result is `[const i32]`. The SC028E that follows names
// the argument E came from and the parameter spelling that fits both callers.

fn <E impl Copyable> to_vector(s: [E;]) -> [E] {
    var out: [E]
    for var i: usize = 0; i < s.size(); i += 1 {
        out.push(s[i])
    }

    return out
}

fn <E impl Copyable> to_vector_any(s: [const E;]) -> [E] {
    var out: [E]
    for var i: usize = 0; i < s.size(); i += 1 {
        out.push(s[i])
    }

    return out
}

class Bag {
    var n: i32 = 0

    fn <E impl Copyable> grab(self, s: [E;]) -> [E] {
        var out: [E]
        for var i: usize = 0; i < s.size(); i += 1 {
            out.push(s[i])
        }

        return out
    }
}

fn initializer() {
    var arr: [i32; 3] = [1, 2, 3]
    var v:   [i32]    = to_vector(arr[0..])
}

fn assignment() {
    var arr: [i32; 3] = [1, 2, 3]
    var v:   [i32]
    v = to_vector(arr[1..])
}

fn returned() -> [i32] {
    var arr: [i32; 3] = [1, 2, 3]
    return to_vector(arr[..])
}

fn method() {
    var arr: [i32; 3] = [1, 2, 3]
    var b             = Bag()
    var v:   [i32]    = b.grab(arr[0..])
}

// A const container has no writable view: only the first half of the note.
fn const_container() {
    const c: [i32] = [1, 2, 3]
    var   v: [i32] = to_vector(c[0..])
}

// Another cause: the element types differ, E's const is not the difference.
fn other_cause() {
    var arr: [i32; 3] = [1, 2, 3]
    var v:   [i64]    = to_vector(arr[0..])
}

// The parameter spelled [const E;] returns [i32] for every caller.
fn fine() {
    var arr: [i32; 3] = [1, 2, 3]
    var v:   [i32]    = to_vector_any(arr[0..])
    var w:   [i32]    = to_vector(arr)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.diag
// RUN: %FileCheck %s --check-prefix=DIAG < %t.diag
// DIAG:      generic_result_deduced_const_note.k:39:{{[0-9]+}}: error [SC028E]: cannot convert '[const i32]' to '[i32]'
// DIAG-NEXT: generic_result_deduced_const_note.k:39:{{[0-9]+}}: note [I900N]: 'E' was deduced as 'const i32' from this argument; declare the parameter '[const E;]'; a range subscript passed as an argument is read through 'op []'; bind a writable view first: 'var s: [i32;] = arr[0..]'
// DIAG:      generic_result_deduced_const_note.k:45:{{[0-9]+}}: error [SC028E]: cannot convert '[const i32]' to '[i32]'
// DIAG-NEXT: generic_result_deduced_const_note.k:45:{{[0-9]+}}: note [I900N]: 'E' was deduced as 'const i32' from this argument; declare the parameter '[const E;]'; {{.*}}'var s: [i32;] = arr[1..]'
// DIAG:      generic_result_deduced_const_note.k:50:{{[0-9]+}}: error [SC028E]: cannot convert '[const i32]' to '[i32]'
// DIAG-NEXT: generic_result_deduced_const_note.k:50:{{[0-9]+}}: note [I900N]: 'E' was deduced as 'const i32' from this argument; declare the parameter '[const E;]'; {{.*}}'var s: [i32;] = arr[..]'
// DIAG:      generic_result_deduced_const_note.k:56:{{[0-9]+}}: error [SC028E]: cannot convert '[const i32]' to '[i32]'
// DIAG-NEXT: generic_result_deduced_const_note.k:56:{{[0-9]+}}: note [I900N]: 'E' was deduced as 'const i32' from this argument; declare the parameter '[const E;]'; {{.*}}'var s: [i32;] = arr[0..]'
// DIAG:      generic_result_deduced_const_note.k:62:{{[0-9]+}}: error [SC028E]: cannot convert '[const i32]' to '[i32]'
// DIAG-NEXT: generic_result_deduced_const_note.k:62:{{[0-9]+}}: note [I900N]: 'E' was deduced as 'const i32' from this argument; declare the parameter '[const E;]'{{$}}
// DIAG:      generic_result_deduced_const_note.k:68:{{[0-9]+}}: error [SC028E]: cannot convert '[const i32]' to '[i64]'
// DIAG-NOT:  note
// DIAG-NOT:  error
