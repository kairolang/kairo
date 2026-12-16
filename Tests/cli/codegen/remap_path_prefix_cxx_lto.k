// --remap-path-prefix covers the name a C or C++ input's bitcode carries: the
// same files built in two directories, each mapped to one name, link to the
// same program under thin LTO. The name is in the hash thin LTO puts in the
// symbol of a local it promotes (`.str.llvm.<hash>`), so the raw path gave
// each directory other symbol names. An object with no `-o` is still written
// beside the run, not under the mapped name.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: host-linux
// RUN: rm -rf %t.d && mkdir -p %t.d/one %t.d/longer/two
// RUN: cp %S/inputs/remap_cxx/tag.cpp %S/inputs/remap_cxx/main.cpp %t.d/one
// RUN: cp %S/inputs/remap_cxx/tag.cpp %S/inputs/remap_cxx/main.cpp %t.d/longer/two
// RUN: cd %t.d/one && env KAIRO_NO_CACHE=1 %kairo tag.cpp main.cpp --lto=thin -O2 -o m --cache-dir obj --remap-path-prefix=%t.d/one=/src
// RUN: cd %t.d/longer/two && env KAIRO_NO_CACHE=1 %kairo tag.cpp main.cpp --lto=thin -O2 -o m --cache-dir obj --remap-path-prefix=%t.d/longer/two=/src
// RUN: %FileCheck %s --input-file=%t.d/one/m
// CHECK: .str.llvm.
// RUN: cmp %t.d/one/m %t.d/longer/two/m
// RUN: cd %t.d/one && env KAIRO_NO_CACHE=1 %kairo tag.cpp -c --emit llvm-ir -o tag.ll --remap-path-prefix=%t.d/one=/src
// RUN: %FileCheck %s --check-prefix=IR --input-file=%t.d/one/tag.ll
// IR: source_filename = "/src/tag.cpp"
// RUN: cd %t.d/one && env KAIRO_NO_CACHE=1 %kairo tag.cpp -c --remap-path-prefix=%t.d/one=/src
// RUN: test -f %t.d/one/tag.o
