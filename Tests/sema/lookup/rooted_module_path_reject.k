// A member a module does not declare is R025E through a rooted path, as
// through the plain one, never an internal error at code generation; `.`
// after a rooted module is R027E, as after a plain one.

module m {
    pub fn f() -> i32 {
        return 3
    }
}

fn rooted() -> i32 {
    return ::m::nope()
}

fn plain() -> i32 {
    return m::nope()
}

fn dot() -> i32 {
    return ::m.f()
}

// --- lit wiring ---
// RUN: { %kairo %s 2>&1 || true; } | %FileCheck %s --implicit-check-not=I003E
// CHECK: rooted_module_path_reject.k:12:{{[0-9]+}}: error [R025E]: no member named 'nope' in module 'm'
// CHECK: rooted_module_path_reject.k:16:{{[0-9]+}}: error [R025E]: no member named 'nope' in module 'm'
// CHECK: rooted_module_path_reject.k:20:{{[0-9]+}}: error [R027E]: '.' cannot follow a module; use '::' to name a member of 'm'
