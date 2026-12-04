// A function named without the call's `()` where its result fits gets
// "did you mean to call it?" and a `()` fix-it in every position: an
// initializer, a return, a condition, an operand, a field's default, an
// argument (the not-viable note), a method named through a value, an
// overload set with one candidate that takes no arguments, and a function
// whose parameters are all defaulted. A function-typed slot wants the
// function itself: no fix-it there.

fn get_n() -> i32 { return 3 }
fn is_ready() -> bool { return true }
fn take(x: i32) -> i32 { return x }
fn take_fn(f: fn () -> i32) -> i32 { return f() }
fn dflt(a: i32 = 2) -> i32 { return a }
fn two() -> i32 { return 2 }
fn two(a: i32) -> i32 { return a }

class S {
    var v: i32
    fn len(self) -> i32 { return self.v }
}

class F {
    var n: i32 = get_n
}

fn init_pos() -> i32 {
    var n: i32 = get_n
    return n
}

fn return_pos() -> i32 {
    return get_n
}

fn cond_pos() {
    if is_ready { }
}

fn operand_pos() -> i32 {
    return get_n + 1
}

fn arg_pos() -> i32 {
    return take(get_n)
}

fn method_pos(s: S) -> i32 {
    var k: i32 = s.len
    return k
}

fn defaults_pos() -> i32 {
    var k: i32 = dflt
    return k
}

fn overload_pos() -> i32 {
    var k: i32 = two
    return k
}

// The function itself is wanted: nothing to call.
fn fn_slots() -> i32 {
    var p: fn () -> i32 = get_n
    return take_fn(get_n) + p()
}

// An overload set is no value even here, but `two()` is no `fn` either.
fn fn_slot_overload() -> i32 {
    var q: fn () -> i32 = two
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error ["
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=FIX --implicit-check-not=fix-it
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=NOTE
// DIAG-DAG: {{.*}}uncalled_fn_positions.k:23:18: error [SC001E]: 'get_n' is a function; did you mean to call it?
// DIAG-DAG: {{.*}}uncalled_fn_positions.k:27:18: error [SC001E]: 'get_n' is a function; did you mean to call it?
// DIAG-DAG: {{.*}}uncalled_fn_positions.k:32:12: error [SC001E]: 'get_n' is a function; did you mean to call it?
// DIAG-DAG: {{.*}}uncalled_fn_positions.k:36:8: error [SC001E]: 'is_ready' is a function; did you mean to call it?
// DIAG-DAG: {{.*}}uncalled_fn_positions.k:40:12: error [SC001E]: 'get_n' is a function; did you mean to call it?
// DIAG-DAG: {{.*}}uncalled_fn_positions.k:44:12: error [SC063E]: no matching overload for call to 'take'
// DIAG-DAG: {{.*}}uncalled_fn_positions.k:48:18: error [SC094E]: 's.len' is a function, not a value here; call it
// DIAG-DAG: {{.*}}uncalled_fn_positions.k:53:18: error [SC001E]: 'dflt' is a function; did you mean to call it?
// DIAG-DAG: {{.*}}uncalled_fn_positions.k:58:18: error [SC094E]: 'two' names an overloaded function, not a value; call it
// DIAG-DAG: {{.*}}uncalled_fn_positions.k:70:27: error [SC094E]: 'two' names an overloaded function, not a value; call it
// FIX-DAG: fix-it:{{.*}}:{23:23-23:23}:"()"
// FIX-DAG: fix-it:{{.*}}:{27:23-27:23}:"()"
// FIX-DAG: fix-it:{{.*}}:{32:17-32:17}:"()"
// FIX-DAG: fix-it:{{.*}}:{36:16-36:16}:"()"
// FIX-DAG: fix-it:{{.*}}:{40:17-40:17}:"()"
// FIX-DAG: fix-it:{{.*}}:{44:22-44:22}:"()"
// FIX-DAG: fix-it:{{.*}}:{48:23-48:23}:"()"
// FIX-DAG: fix-it:{{.*}}:{53:22-53:22}:"()"
// FIX-DAG: fix-it:{{.*}}:{58:21-58:21}:"()"
// NOTE: {{.*}}uncalled_fn_positions.k:11:1: note [I900N]: candidate not viable: cannot convert argument of type '{{.*}}' to parameter 'x' of type 'i32'; did you mean to call 'get_n'?
