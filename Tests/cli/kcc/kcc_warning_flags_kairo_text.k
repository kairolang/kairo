// A warning flag of a C++ file that includes a .k is about the C++ file and the
// C++ headers, never about the text the compiler makes for a Kairo module: not
// in the C++ file's own compile, which reads the module's interface and its
// generic bodies, and not in the compile of the modules beside it. A .k file's
// warnings are Kairo's

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d

// The modules' compile and the link, then the C++ file alone
// RUN: %kcc -std=c++23 -Wall -Wextra -Wpedantic -Werror %S/inputs/warning_flags/quiet.cpp -o %t.d/app > %t.d/app.txt 2>&1
// RUN: test ! -s %t.d/app.txt
// RUN: %t.d/app | %FileCheck %s
// CHECK: 7 3 5
// RUN: %kcc -std=c++23 -c -Wall -Wextra -Wpedantic -Werror %S/inputs/warning_flags/quiet.cpp -o %t.d/quiet.o > %t.d/quiet.txt 2>&1
// RUN: test ! -s %t.d/quiet.txt

// Every warning clang has: none in a .k, none in a header of the runtime
// RUN: %kcc -std=c++23 -Weverything %S/inputs/warning_flags/quiet.cpp -o %t.d/every 2>&1 | %FileCheck %s --check-prefix=EVERY --allow-empty --implicit-check-not=".k:" --implicit-check-not="/rt/"
// EVERY: quiet.cpp:
// RUN: %kcc -std=c++23 -c -Wold-style-cast -Werror %S/inputs/warning_flags/quiet.cpp -o %t.d/cast.o > %t.d/cast.txt 2>&1
// RUN: test ! -s %t.d/cast.txt

// What the C++ file does with a Kairo function is about the C++ file (one that
// can panic is [[nodiscard]]), and a C++ header the .k imports is a C++ header
// RUN: %kcc -std=c++23 -c -DLOUD -Wall -Wextra %S/inputs/warning_flags/loud.cpp -o %t.d/loud.o 2>&1 | %FileCheck %s --check-prefix=LOUD --implicit-check-not="k: warning" --implicit-check-not="unused parameter"
// LOUD-DAG: gauge.hh:6:{{[0-9]+}}: warning [C1120W]: unused variable 'spare'
// LOUD-DAG: loud.cpp:4:{{[0-9]+}}: warning [C1120W]: unused variable 'left_over'
// LOUD-DAG: loud.cpp:5:{{[0-9]+}}: warning {{.*}}ignoring return value of
// RUN: not %kcc -std=c++23 -c -Wall -Werror %S/inputs/warning_flags/loud.cpp -o %t.d/werror.o 2>&1 | %FileCheck %s --check-prefix=WERROR
// WERROR: loud.cpp:4:{{[0-9]+}}: error [C1120E]: unused variable 'left_over'

// What clang shows with no flag at all it shows in a .k too, and no flag makes
// that an error
// RUN: %kcc -std=c++23 -c %S/inputs/warning_flags/calls_old.cpp -o %t.d/old.o 2>&1 | %FileCheck %s --check-prefix=OLD
// RUN: %kcc -std=c++23 -c -Wall -Werror %S/inputs/warning_flags/calls_old.cpp -o %t.d/old.o 2>&1 | %FileCheck %s --check-prefix=OLD
// RUN: %kcc -std=c++23 -c -Werror=deprecated-declarations %S/inputs/warning_flags/calls_old.cpp -o %t.d/old.o 2>&1 | %FileCheck %s --check-prefix=OLD
// OLD: calls_old.k:4:{{[0-9]+}}: warning {{.*}}'old_one<int>' is deprecated: use fresh
// RUN: %kcc -std=c++23 -c -Wno-deprecated-declarations %S/inputs/warning_flags/calls_old.cpp -o %t.d/old.o > %t.d/old.txt 2>&1
// RUN: test ! -s %t.d/old.txt

// A pragma around the include of a .k is the C++ file's word on that .k alone
// RUN: %kcc -std=c++23 -c -DHIDE %S/inputs/warning_flags/region.cpp -o %t.d/region.o 2>&1 | %FileCheck %s --check-prefix=HIDE --implicit-check-not="calls_old.k"
// HIDE: also_old.k:4:{{[0-9]+}}: warning {{.*}}is deprecated
// RUN: %kcc -std=c++23 -c -Wall -Werror -DHIDE_LAST %S/inputs/warning_flags/region.cpp -o %t.d/region.o 2>&1 | %FileCheck %s --check-prefix=LAST --implicit-check-not="also_old.k"
// LAST: calls_old.k:4:{{[0-9]+}}: warning {{.*}}is deprecated
// RUN: not %kcc -std=c++23 -c -DFAIL %S/inputs/warning_flags/region.cpp -o %t.d/region.o 2>&1 | %FileCheck %s --check-prefix=FAIL
// FAIL-DAG: calls_old.k:4:{{[0-9]+}}: error {{.*}}is deprecated
// FAIL-DAG: also_old.k:4:{{[0-9]+}}: warning {{.*}}is deprecated

// The same through a precompiled header, for each .k it includes
// RUN: %kcc -std=c++23 -Wall -Wextra -Werror -x c++-header %S/inputs/warning_flags/two.hh -o %t.d/two.hh.pch
// RUN: %kcc -std=c++23 -c -Wall -Wextra -Werror -include-pch %t.d/two.hh.pch %S/inputs/warning_flags/two.cpp -o %t.d/two.o 2>&1 | %FileCheck %s --check-prefix=PCH --implicit-check-not="unused parameter" --implicit-check-not="error"
// PCH: calls_old.k:4:{{[0-9]+}}: warning {{.*}}is deprecated

// A warning -Wno-error=x keeps a warning is no error for the engine either
// RUN: %kcc -std=c++23 -c -Wall -Werror -Wno-error=unused-variable -Wno-error=unused-result %S/inputs/warning_flags/loud.cpp -o %t.d/kept.o 2>&1 | %FileCheck %s --check-prefix=KEPT
// KEPT: loud.cpp:4:{{[0-9]+}}: warning [C1120W]: unused variable 'left_over'

// -Wno-error undoes the -Werror before it, as clang has it
// RUN: %kcc -std=c++23 -c -Wall -Werror -Wno-error %S/inputs/warning_flags/loud.cpp -o %t.d/undone.o 2>&1 | %FileCheck %s --check-prefix=KEPT
// RUN: not %kcc -std=c++23 -c -Wall -Wno-error -Werror %S/inputs/warning_flags/loud.cpp -o %t.d/undone.o 2>&1 | %FileCheck %s --check-prefix=WERROR

// Kairo's own warnings of the .k still show, those of an instance the C++ file
// makes included
// RUN: %kcc -std=c++23 -c -Wall %S/inputs/warning_flags/own.cpp -o %t.d/own.o 2>&1 | %FileCheck %s --check-prefix=OWN
// OWN-DAG: own.k:2:{{[0-9]+}}: warning [SC031W]: redundant cast
// OWN-DAG: own.k:8:{{[0-9]+}}: warning [R010W]: "a narrow type"

// The dependency file names the .k and the C++ header it imports
// RUN: %kcc -std=c++23 -c -Wall -MMD -MF %t.d/quiet.d %S/inputs/warning_flags/quiet.cpp -o %t.d/dep.o
// RUN: %FileCheck %s --check-prefix=DEP < %t.d/quiet.d
// DEP-DAG: shelf.k
// DEP-DAG: gauge.hh
