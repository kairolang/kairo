// A warning flag of a build is about its C++. In the compile of a .k file clang
// warns as if none were given: nothing about the text of the library, whose loop
// is part of this file, and about the file itself only what clang shows by
// default or a code names. A C++ header the file imports is C++

fn total(const xs: [f64]) -> f64 {
    var sum = 0.0
    for x in xs {
        sum += x
    }

    return sum
}

fn main() -> i32 {
    return if (total([1.0, 2.0]) == 3.0) => (0) else => 1
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// The first link compiles the runtime too, whose C takes no flag either
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kcc -std=c++23 -Wall -Wextra -Wpedantic -Werror %s -o %t.d/app > %t.d/app.txt 2>&1
// RUN: test ! -s %t.d/app.txt
// RUN: %t.d/app
// RUN: %kcc -std=c++20 -Wall -Wextra -pedantic -Werror -O2 -g -c %s -o %t.d/o.o > %t.d/o.txt 2>&1
// RUN: test ! -s %t.d/o.txt
// RUN: %kcc -std=c++23 -Weverything -Werror -c %s -o %t.d/every.o > %t.d/every.txt 2>&1
// RUN: test ! -s %t.d/every.txt

// A header keeps its warnings, beside a C++ file that does not include it too
// RUN: %kcc -std=c++23 -Wall -DLOUD -c %S/inputs/own_compile/uses.k -o %t.d/uses.o 2>&1 | %FileCheck %s --check-prefix=HEADER --implicit-check-not=".k:"
// RUN: %kcc -std=c++23 -Wall -DLOUD %S/inputs/own_compile/uses.k %S/inputs/own_compile/alone.cpp -o %t.d/beside 2>&1 | %FileCheck %s --check-prefix=HEADER --implicit-check-not=".k:"
// HEADER: part.hh:5:{{[0-9]+}}: warning [C1120W]: unused variable 'spare'
// RUN: not %kcc -std=c++23 -Wall -Werror -DLOUD -c %S/inputs/own_compile/uses.k -o %t.d/uses.o 2>&1 | %FileCheck %s --check-prefix=HEADERR --implicit-check-not=".k:"
// HEADERR: part.hh:5:{{[0-9]+}}: error [C1120E]: unused variable 'spare'
// RUN: cd %S/inputs/own_compile && %kcc -std=c++23 -Wall -Wextra -Wpedantic -Werror uses.k main.cpp -o %t.d/both
// RUN: %t.d/both | %FileCheck %s --check-prefix=RUN3
// RUN3: 3

// The project's own .k: what clang shows by default, and what a code names, by
// its own number or by that of a group which holds it (C1098, unused)
// RUN: %kcc -std=c++23 -Wall -Wextra -c %S/inputs/own_compile/own.k -o %t.d/own.o 2>&1 | %FileCheck %s --check-prefix=OWN --implicit-check-not=C1120 --implicit-check-not="lib/builtin"
// OWN: own.k:9:{{[0-9]+}}: warning [C1119W]
// RUN: %kcc -std=c++23 -Xkairo -W -Xkairo C1120W -c %S/inputs/own_compile/own.k -o %t.d/own.o 2>&1 | %FileCheck %s --check-prefix=NAMED --implicit-check-not="string.k"
// RUN: %kcc -std=c++23 -Xkairo -W -Xkairo C1098 -c %S/inputs/own_compile/own.k -o %t.d/own.o 2>&1 | %FileCheck %s --check-prefix=NAMED --implicit-check-not="string.k"
// NAMED: own.k:8:{{[0-9]+}}: warning [C1120W]: unused variable 'b'
// RUN: not %kcc -std=c++23 -Xkairo --error=C1120 -c %S/inputs/own_compile/own.k -o %t.d/own.o 2>&1 | %FileCheck %s --check-prefix=DENIED --implicit-check-not="string.k"
// RUN: not %kcc -std=c++23 -Xkairo --error=C1098 -c %S/inputs/own_compile/own.k -o %t.d/own.o 2>&1 | %FileCheck %s --check-prefix=DENIED --implicit-check-not="string.k"
// RUN: not %kcc -std=c++23 -Xkairo --forbid=C1098 -c %S/inputs/own_compile/own.k -o %t.d/own.o 2>&1 | %FileCheck %s --check-prefix=DENIED --implicit-check-not="string.k"
// DENIED: own.k:8:{{[0-9]+}}: error [C1120E]: unused variable 'b'
// RUN: not %kcc -std=c++23 -Xkairo --error=C1098 -DLOUD -c %S/inputs/own_compile/uses.k -o %t.d/uses.o 2>&1 | %FileCheck %s --check-prefix=HEADERR --implicit-check-not=".k:"
