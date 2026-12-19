// The old destructor spelling `fn op delete(self)` is S090E in a library file
// too: a file placed in the builtin tree gets no exemption.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %overlay_builtins %t.lib base/op_delete_probe.k=%S/inputs/op_delete_in_builtin.k
// RUN: { %kairo_overlay --builtins-dir=%t.lib/builtin %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: op_delete_probe.k:6:11: error [S090E]: the destructor is spelled 'fn op finally(self)'; 'op delete' is not a destructor
