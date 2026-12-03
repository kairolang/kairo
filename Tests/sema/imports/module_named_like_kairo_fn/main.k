// A module and a Kairo function under one name: `import util` beside
// `import other::util`. A `::` step needs a scope, so `util::helper` is the
// module's; a call is the function's.

import util
import other::util

fn main() -> i32 {
    if util::helper() != 40 || util() != 2 {
        return 1
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: cd %S && %kairo main.k -o %t.exe
// RUN: %t.exe
