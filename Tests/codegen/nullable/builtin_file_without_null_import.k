// A builtin file that writes `T?` without `import builtin::Null` is lowered
// like any other: its nulls, tests and coalescing reach codegen lowered.

fn main() -> i32 {
    var none: i32 = builtin_use(0)
    var some: i32 = builtin_use(2)
    if builtin_opt(0)? {
        return 1
    }

    return none + some - 11
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.lib
// RUN: rm -f %t.exe
// RUN: %overlay_builtins %t.lib base/builtin_null.k=%S/inputs/builtin_null.k
// RUN: %kairo_overlay --builtins-dir=%t.lib/builtin %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
