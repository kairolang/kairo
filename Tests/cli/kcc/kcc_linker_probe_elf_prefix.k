// A link of linker words alone prints the linker's stderr as the linker wrote
// it, program prefix included: build systems tell the linker flavors apart by
// that prefix and by the banner's stream. ld.lld writes its -v banner to
// stdout, ld64.lld to stderr (kcc_linker_probe_ld64_prefix).

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-linux-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d

// RUN: cd %t.d && not %kcc --target=x86_64-linux-gnu -Wl,-v > v.out 2> v.err
// RUN: %FileCheck %s --check-prefix=OUT < %t.d/v.out
// OUT: {{^}}LLD {{[0-9]+\.[0-9]+\.[0-9]+}}
// RUN: %FileCheck %s --check-prefix=ERR < %t.d/v.err
// ERR: {{^}}ld.lld: error: undefined symbol: main
// ERR: error [L002E]: linker command failed with exit code 1
