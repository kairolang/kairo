// A C++ default argument can be the place of the call that leaves it out. The
// object then holds a line of the Kairo file without debug information too: a
// call that moves, in its line alone or with its file, compiles its file again,
// and a file with no such call is reused when its lines move

ffi "c++" import "inputs/caller_place.hh"
import self::inputs::caller_place_quiet

fn main() -> i32 {
    by_line()
    by_location(1)
    by_other()
    by_template(2)
    by_column()
    by_file()
    var s = Stamp()
    by_location(s.line)
    return caller_place_quiet::zero()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot, shell
// RUN: rm -rf %t.c %t.d %t.e && mkdir -p %t.d/inputs && cp %s %t.d/place.k
// RUN: cp %S/inputs/caller_place.hh %S/inputs/caller_place_quiet.k %t.d/inputs/
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/place.k -v -o %t.d/a.exe --cache-dir %t.c 2>&1 | %FileCheck %s --check-prefix=NEW
// RUN: %t.d/a.exe | %FileCheck %s --check-prefix=FIRST

// two files with a line more at the top
// RUN: echo > %t.d/place.k && cat %s >> %t.d/place.k
// RUN: echo > %t.d/inputs/caller_place_quiet.k && cat %S/inputs/caller_place_quiet.k >> %t.d/inputs/caller_place_quiet.k
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/place.k -v -o %t.d/a.exe --cache-dir %t.c 2>&1 | %FileCheck %s --check-prefix=MOVED
// RUN: %t.d/a.exe | %FileCheck %s --check-prefix=SECOND
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/place.k -v -o %t.d/a.exe --cache-dir %t.c 2>&1 | %FileCheck %s --check-prefix=SAME

// the same line, two columns further to the right
// RUN: %t.d/a.exe > %t.d/left
// RUN: sed 's/^    by_column()/      by_column()/' %t.d/place.k > %t.d/right.k && mv %t.d/right.k %t.d/place.k
// RUN: env KAIRO_NO_CACHE=0 %kairo %t.d/place.k -o %t.d/a.exe --cache-dir %t.c && %t.d/a.exe > %t.d/right
// RUN: cat %t.d/left %t.d/right | %FileCheck %s --check-prefix=RIGHT

// the same text in another folder
// RUN: cp -r %t.d %t.e && env KAIRO_NO_CACHE=0 %kairo %t.e/place.k -o %t.e/a.exe --cache-dir %t.c && %t.e/a.exe | %FileCheck %s --check-prefix=OTHER

// NEW: incremental: compiling {{.*}}place (
// FIRST: line 10
// FIRST-NEXT: call 1 at 11
// FIRST-NEXT: other 12
// FIRST-NEXT: template 2 at 13
// FIRST-NEXT: column
// FIRST-NEXT: file {{.*}}.d/place.k
// FIRST-NEXT: call 16 at 17
// FIRST-NEXT: in zero
// MOVED-DAG: incremental: compiling {{.*}}place (
// MOVED-DAG: incremental: reused {{.*}}caller_place_quiet (
// SECOND: line 11
// SECOND-NEXT: call 1 at 12
// SECOND-NEXT: other 13
// SECOND-NEXT: template 2 at 14
// SECOND: call 17 at 18
// SAME: incremental: reused {{.*}}place (
// RIGHT: column [[#COLUMN:]]
// RIGHT: line 11
// RIGHT: column [[#COLUMN+2]]{{$}}
// OTHER: file {{.*}}.e/place.k
