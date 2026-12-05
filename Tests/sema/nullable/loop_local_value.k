// A loop that assigns a proven nullable from a local declared in its body
// keeps it proven when that local holds a value known non-null on the path
// to the assignment, exactly as assigning the local's initializer would.
// Each `ok_*` below has no error; each `bad_*` has exactly one, at the
// marked read. Covered:
//   - the local spelled `var p = &a`, `var *p = &a` and `var p? = &a`, and a
//     local copied from such a local;
//   - the local's initializer may be null: the assignment loses it;
//   - the local is reassigned a value that may be null before the
//     assignment: lost;
//   - the assignment sits in a nested loop that reassigns the local after
//     it, so the inner loop's next pass reads the nullable: lost.
// The run is codegen/nullable/loop_local_value.k.

fn maybe(p: *i32) -> (*i32)? { return p }

fn ok_plain(n: i32) -> i32 {
    var a: i32 = 2
    var q: (*i32)? = &a
    var i = 0
    while i < n {
        var p = &a
        i += *q
        q = p
    }
    return i
}

fn ok_star(n: i32) -> i32 {
    var a: i32 = 2
    var q: (*i32)? = &a
    var i = 0
    while i < n {
        var *p = &a
        i += *q
        q = p
    }
    return i
}

fn ok_shorthand(n: i32) -> i32 {
    var a: i32 = 2
    var q: (*i32)? = &a
    var i = 0
    while i < n {
        var p? = &a
        i += *q
        q = p
    }
    return i
}

fn ok_copied(n: i32) -> i32 {
    var a: i32 = 2
    var q: (*i32)? = &a
    var i = 0
    while i < n {
        var p = &a
        var r = p
        i += *q
        q = r
    }
    return i
}

fn bad_maybe_init(n: i32) -> i32 {
    var a: i32 = 2
    var q: (*i32)? = &a
    var i = 0
    while i < n {
        var p = maybe(&a)
        i += *q
        q = p
    }
    return i
}

fn bad_reassigned(n: i32) -> i32 {
    var a: i32 = 2
    var q: (*i32)? = &a
    var i = 0
    while i < n {
        var p? = &a
        i += *q
        p = maybe(&a)
        q = p
    }
    return i
}

fn bad_nested(n: i32) -> i32 {
    var a: i32 = 2
    var q: (*i32)? = &a
    var i = 0
    while i < n {
        i += *q
        var p? = &a
        var k = 0
        while k < 2 {
            q = p
            p = maybe(&a)
            k += 1
        }
    }
    return i
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG-NOT: error
// DIAG: loop_local_value.k:72:15: error [SC265E]: 'q' may be null here; check it with 'if q?' first
// DIAG-NEXT: loop_local_value.k:73:9: note [{{.*}}]: 'q' may be changed in the loop here, so it may be null at the top of the loop
// DIAG-NOT: error
// DIAG: loop_local_value.k:84:15: error [SC265E]: 'q' may be null here; check it with 'if q?' first
// DIAG-NEXT: loop_local_value.k:86:9: note [{{.*}}]: 'q' may be changed in the loop here, so it may be null at the top of the loop
// DIAG-NOT: error
// DIAG: loop_local_value.k:96:15: error [SC265E]: 'q' may be null here; check it with 'if q?' first
// DIAG-NEXT: loop_local_value.k:100:13: note [{{.*}}]: 'q' may be changed in the loop here, so it may be null at the top of the loop
// DIAG-NOT: error
