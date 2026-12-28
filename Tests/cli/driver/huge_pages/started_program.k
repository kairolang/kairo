// A program a tool starts is not touched: huge pages stay enabled for it
// (`THP_enabled` in its status, which a process-wide switch would pass down to it)
// and its own allocator's mapping is advised for them.

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %S/inputs/maps.k -o %t/maps.exe
// RUN: printf '#!/bin/sh\ngrep THP_enabled /proc/self/status > %t/thp\nexec %t/maps.exe > %t/smaps\n' > %t/pkg-config
// RUN: chmod +x %t/pkg-config
// RUN: env PKG_CONFIG=%t/pkg-config %kairo %s --pkg-config x --type-check-only
// RUN: grep -qw 1 %t/thp
// RUN: grep -q '^VmFlags:.* hg ' %t/smaps
