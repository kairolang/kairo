// An unmarked top-level macro in a builtin file is `pub`, as every unmarked
// builtin declaration is, so user code reaches it through the builtin
// prelude. The builtin tree has a module.k at its root, so a file under it
// that the preprocessor did not recognise as builtin would get `prot`
// instead, and the expansion below would be an unknown macro.

fn main() -> i32 {
    return overlay_seven! - 7
}

// --- lit wiring -----------------------------------------------------------
// RUN: %overlay_builtins %t.lib base/overlay_seven.k=%S/inputs/macro_default_vis_builtin/seven.k
// RUN: %kairo_overlay --builtins-dir=%t.lib/builtin %s --type-check-only 2>&1 | %FileCheck %s --allow-empty --implicit-check-not="error ["
