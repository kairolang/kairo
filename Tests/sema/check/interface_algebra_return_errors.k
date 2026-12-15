// `-` and `&` on a requirement whose return types differ are SC167E at the
// operator, as `+` is (interfaces.mdx, Composing interfaces): one requirement
// cannot return both. The same return type composes as before.

interface D1 {
    fn get(self) -> i32
    fn other(self)
}

interface D2 { fn get(self) -> i64 }

interface Diff derives D1 - D2 { }

interface Both derives D1 & D2 { fn z(self) }

interface Plus derives D1 + D2 { }

interface E1 {
    fn get(self) -> i32
    fn other(self)
}

interface E2 { fn get(self) -> i32 }

interface OkDiff derives E1 - E2 { }

interface OkBoth derives E1 & E2 { fn z(self) }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: interface_algebra_return_errors.k:12:27: error [SC167E]: 'get' is required twice with the same parameters and different return types; one requirement cannot return both
// CHECK: interface_algebra_return_errors.k:6:5: note [I900N]: 'get' returning 'i32' is declared here
// CHECK: interface_algebra_return_errors.k:10:16: note [I900N]: 'get' returning 'i64' is declared here
// CHECK: interface_algebra_return_errors.k:14:27: error [SC167E]: 'get' is required twice with the same parameters and different return types; one requirement cannot return both
// CHECK: interface_algebra_return_errors.k:6:5: note [I900N]: 'get' returning 'i32' is declared here
// CHECK: interface_algebra_return_errors.k:10:16: note [I900N]: 'get' returning 'i64' is declared here
// CHECK: interface_algebra_return_errors.k:16:27: error [SC167E]: 'get' is required twice with the same parameters and different return types; one requirement cannot return both
// CHECK: interface_algebra_return_errors.k:6:5: note [I900N]: 'get' returning 'i32' is declared here
// CHECK: interface_algebra_return_errors.k:10:16: note [I900N]: 'get' returning 'i64' is declared here
