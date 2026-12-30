// The toolchain's own processes ask for transparent huge pages, as every program
// kairo builds does: the allocator's mapping is advised for them. kairo starts the
// program $PKG_CONFIG names, so that program's parent is kairo

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t && mkdir -p %t
// RUN: printf '#!/bin/sh\ngrep "^VmFlags:" /proc/$PPID/smaps > %t/flags\n' > %t/pkg-config
// RUN: chmod +x %t/pkg-config
// RUN: env PKG_CONFIG=%t/pkg-config %kairo %s --pkg-config x --type-check-only
// RUN: grep -q ' hg ' %t/flags
// RUN: not grep -q ' nh ' %t/flags
