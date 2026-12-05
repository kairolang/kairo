// A --cxx-define that redefines an earlier one is a warning about the command
// line, reported once per compile as a Kairo diagnostic. The runtime a link
// carries compiles without the user's macros, so none of its C files repeats
// the warning as clang's own text. --force-recompile makes the runtime compile
// now rather than come from the toolchain's cache.

ffi "c" import "stdio.h";

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d

// RUN: %kairo %s -o %t.d/a --force-recompile --cxx-define X=1 --cxx-define X=2 > %t.d/out 2>&1
// RUN: %FileCheck %s --input-file=%t.d/out --implicit-check-not='warning generated' --implicit-check-not='In file included from' --implicit-check-not='[C562W]'
// CHECK: warning [C562W]: <command line>:2:9: 'X' macro redefined
// CHECK-NEXT: note [CL001N]: <command line>:1:9: previous definition is here

// RUN: %kairo %s -o %t.d/b --force-recompile --error-format=json --cxx-define X=1 --cxx-define X=2 > %t.d/json 2>&1
// RUN: %FileCheck %s --input-file=%t.d/json --check-prefix=JSON --implicit-check-not='warning generated' --implicit-check-not='In file included from' --implicit-check-not='C562W'
// JSON: "code":"C562W","message":"<command line>:2:9: 'X' macro redefined"

// RUN: not %kairo %s -o %t.d/c --force-recompile -Werror --cxx-define X=1 --cxx-define X=2 > %t.d/werror 2>&1
// RUN: %FileCheck %s --input-file=%t.d/werror --check-prefix=WERROR --implicit-check-not='warning generated' --implicit-check-not='In file included from' --implicit-check-not='[C562'
// WERROR: error [C562E]: <command line>:2:9: 'X' macro redefined
