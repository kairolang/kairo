// Strict warning flags hold for a build of another target: what the runtime's
// headers leave unused there is nothing the project can change

fn total(const xs: [i32]) -> i32 {
    var sum = 0
    for x in xs {
        sum += x
    }

    return sum
}

fn main() -> i32 {
    return total([1, -1])
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-windows-gnu, sysroot-wasm32-wasi
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: %kcc -std=c++23 --target=x86_64-windows-gnu -Wall -Wextra -Wpedantic -Werror -c %s -o %t.d/win.o > %t.d/win.txt 2>&1
// RUN: test ! -s %t.d/win.txt
// RUN: %kcc -std=c++23 --target=x86_64-windows-gnu -Wall -Wextra -Wpedantic -Werror -c %S/inputs/warning_flags/quiet.cpp -o %t.d/host.o > %t.d/host.txt 2>&1
// RUN: test ! -s %t.d/host.txt
// RUN: %kcc -std=c++23 --target=wasm32-wasip1 -Wall -Wextra -Wpedantic -Werror -c %s -o %t.d/wasi.o > %t.d/wasi.txt 2>&1
// RUN: test ! -s %t.d/wasi.txt
