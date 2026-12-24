// --emit-project writes kairo_compile.json in the current directory and
// compiles nothing: one entry per .k input with the words that change what is
// checked. Outputs, caches, thread counts and the inputs are not among them

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t && mkdir -p %t/inc
// RUN: echo 'fn main() { }' > %t/main.k
// RUN: cd %t && %kairo_bin ./main.k -I inc -DLIMIT=4 -O2 -fimplicit-conv -o out --threads 2 --cache-dir=cache --emit-project | %FileCheck %s --check-prefix=SAY
// SAY: created kairo_compile.json
// RUN: test ! -e %t/out
// RUN: test ! -e %t/cache
// RUN: %FileCheck %s --input-file %t/kairo_compile.json
// CHECK:      "entries": [
// CHECK-NEXT:   {
// CHECK-NEXT:     "args": [
// CHECK-NEXT:       "-I",
// CHECK-NEXT:       "inc",
// CHECK-NEXT:       "-DLIMIT=4",
// CHECK-NEXT:       "-O2",
// CHECK-NEXT:       "-fimplicit-conv"
// CHECK-NEXT:     ],
// CHECK-NEXT:     "directory": ".",
// CHECK-NEXT:     "entry": "main.k"
// CHECK-NEXT:   }
// CHECK-NEXT: ],
// CHECK-NEXT: "version": 1
//
// The same command again changes nothing
// RUN: cp %t/kairo_compile.json %t/first
// RUN: cd %t && %kairo_bin ./main.k -I inc -DLIMIT=4 -O2 -fimplicit-conv --emit-project
// RUN: cmp %t/first %t/kairo_compile.json
//
// A file that is there keeps its default_args, its other entries and what this
// command does not know; the entry for main.k is replaced, not repeated
// RUN: echo '{"version":1,"note":"kept","default_args":["-I","lib"],"entries":[{"entry":"other.k","args":["-I","o"]},{"entry":"main.k","args":["-DOLD"],"directory":"."},{"entry":"main.k","args":["-DSUB"],"directory":"sub"}]}' > %t/kairo_compile.json
// RUN: cd %t && %kairo_bin main.k --emit-project | %FileCheck %s --check-prefix=UPD
// UPD: updated kairo_compile.json
// RUN: %FileCheck %s --check-prefix=KEPT --input-file %t/kairo_compile.json
// KEPT: "default_args": [
// KEPT-NEXT: "-I",
// KEPT-NEXT: "lib"
// KEPT: "entry": "other.k"
// KEPT-NOT: -DOLD
// KEPT: "args": []
// KEPT: "entry": "main.k"
// KEPT: "-DSUB"
// KEPT: "note": "kept"
//
// A file that does not parse is an error and is left as it is
// RUN: echo '{ nope' > %t/kairo_compile.json
// RUN: cp %t/kairo_compile.json %t/before
// RUN: cd %t && { not %kairo main.k --emit-project 2>&1; } | %FileCheck %s --check-prefix=BAD
// BAD: [U001E]{{.*}}cannot update 'kairo_compile.json', which is left as it is
// RUN: cmp %t/before %t/kairo_compile.json
