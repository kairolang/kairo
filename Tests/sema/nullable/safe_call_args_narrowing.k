// `x?.f(args)` runs the call, arguments included, only when every `?.`
// prefix of the receiver chain holds a value (nullables.mdx, Safe access),
// so the arguments are typed with each prefix that is a place proven:
// the receiver itself, a chain of `?.` links, a field path. A prefix that
// is no place (a call's result) proves nothing, an argument's own write
// (`@inout`) still lands before a later argument reads the place, another
// nullable is not touched, and past the call the receiver is as unproven
// as it was before it. The run is codegen/nullable/safe_call_args.k and
// codegen/nullable/safe_call_args_chain_run.k.

class B {
    pub var d: i32 = 5
    fn get(const self, k: i32, j: i32) -> i32 {
        return self.d + k + j
    }
}

class A {
    pub var c: i32 = 1
    pub var b: B?  = null
}

class S {
    pub var v: i32 = 3
    fn add(const self, k: i32) -> i32 {
        return self.v + k
    }
}

class O {
    pub var s: S? = null
}

fn clear(@inout x: S?) -> i32 {
    x = null
    return 0
}

fn mk(x: S?) -> S? {
    return x
}

// proven: no diagnostic
fn receiver(x: S?) -> i32 {
    var r? = x?.add(x.v)
    return r ?? 0
}

fn chain(a: A?) -> i32 {
    var r? = a?.b?.get(a.c, a.b.d)
    return r ?? 0
}

fn field_path(o: O) -> i32 {
    var r? = o.s?.add(o.s.v)
    return r ?? 0
}

// not proven
fn after_call(x: S?) -> i32 {
    var r? = x?.add(x.v)
    return x.v
}

fn not_a_place(x: S?) -> i32 {
    var r? = mk(x)?.add(x.v)
    return r ?? 0
}

fn written_by_arg(x: S?) -> i32 {
    var y: S? = x
    var r?    = y?.add(clear(&y) + y.v)
    return r ?? 0
}

fn other_nullable(x: S?, z: S?) -> i32 {
    var r? = x?.add(z.v)
    return r ?? 0
}

fn later_link_only(a: A?) -> i32 {
    var r? = a?.b?.get(a.c, a.b.d)
    var s? = a?.c
    return a.c
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG-NOT: {{error|warning}}
// DIAG: safe_call_args_narrowing.k:62:12: error [SC265E]: 'x' may be null here; check it with 'if x?' first
// DIAG-NOT: {{error|warning}}
// DIAG: safe_call_args_narrowing.k:66:25: error [SC265E]: 'x' may be null here; check it with 'if x?' first
// DIAG-NOT: {{error|warning}}
// DIAG: safe_call_args_narrowing.k:72:36: error [SC265E]: 'y' may be null here; check it with 'if y?' first
// DIAG-NEXT: safe_call_args_narrowing.k:72:31: note [{{.*}}]: this '@inout' argument lets the call change 'y'
// DIAG-NOT: {{error|warning}}
// DIAG: safe_call_args_narrowing.k:77:21: error [SC265E]: 'z' may be null here; check it with 'if z?' first
// DIAG-NOT: {{error|warning}}
// DIAG: safe_call_args_narrowing.k:84:12: error [SC265E]: 'a' may be null here; check it with 'if a?' first
// DIAG-NOT: {{error|warning}}
