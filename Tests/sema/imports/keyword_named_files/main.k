// A storage or declaration keyword names a module without the `#` escape.
// Directly before `::` the keyword is the name it spells (`thread::sleep(1)`,
// `static::twice(4)`), and it is a segment, the bound name or the `as` name
// of an import (`import self::thread`, `import self::sub::static`,
// `as type`). Without `::` after it the word is still the keyword: the
// thread-local variable below, and `#thread`, which is a different name.

import self::thread
import self::interface::{shape}
import self::sub::static
import self::sub::static as st
import self::thread as thread_mod
import self::interface as type

thread counter: i32 = 4

fn main() -> i32 {
    thread::sleep(1)
    var #thread = thread::id()
    var a = thread_mod::sleep(2) + static::twice(4) + st::twice(1)
    return a + #thread + counter + shape() + type::shape() - 29
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe && rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=OK --allow-empty
// OK-NOT: error
// RUN: %t.exe
