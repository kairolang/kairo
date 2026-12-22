// `copied()` on an iterator over a `[u8]` compiles and runs, as the same chain
// over `[i8]`, `[u16]`, `[i32]`, `[u64]`, `[bool]`, `[char]` and `[f64]` does:
// `Copied::next` instantiates for a byte item. The chain below counts three
// bytes.
//

import std::iter::*
import self::inputs::probe::*

fn main() -> i32 {
    var u: [u8] = [100, 100, 50]
    expect(iter(u.iter()).copied().count() == 3, "copied over bytes")
    return finish()
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d
// RUN: %t.o2.exe
