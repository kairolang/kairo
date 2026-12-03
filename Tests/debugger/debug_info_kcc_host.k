// A C++ file that includes a .k file, compiled by kcc with -g: its compile
// unit stays C++ (its own functions are C++ frames), and its C++ methods keep
// `this`. Only the nodes of the included Kairo file are Kairo's: the ADT's
// `__kairo_*` static flag member is not there.

pub enum Pick {
    One { v: i32 },
    Two,
}

pub fn make(v: i32) -> Pick {
    return Pick::One { v: v }
}

pub class Tally {
    pub var n: i32 = 0

    pub fn add(self, by: i32) -> i32 {
        self.n += by
        return self.n
    }
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, dwarfdump
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: printf '#include "%s"\nstruct Host {\n    int v;\n    int get() { return v; }\n};\nint main() {\n    Host h{2};\n    debug_info_kcc_host::Tally t;\n    auto p = debug_info_kcc_host::make(3);\n    (void)p;\n    return t.add(h.get()) - 2;\n}\n' > %t.d/host.cc
// RUN: %kcc -g -O0 -c %t.d/host.cc -o %t.d/host.o
// RUN: %dwarfdump --debug-info %t.d/host.o > %t.d/host.txt
// RUN: %FileCheck %s < %t.d/host.txt
// RUN: %FileCheck %s --check-prefix=NONE < %t.d/host.txt
// NONE-NOT:   DW_AT_name ("__kairo_niche_count")
// NONE:       DW_TAG_compile_unit
// NONE-NOT:   DW_AT_name ("__kairo_niche_count")
// RUN: %kcc -g -O0 -c %t.d/host.cc -o %t.d/off.o -Xkairo --disable-kairo-pass=debug-names
// RUN: %dwarfdump --debug-info %t.d/off.o | %FileCheck %s --check-prefix=OFF
// OFF:        DW_AT_name ("__kairo_niche_count")
// CHECK:      DW_TAG_compile_unit
// CHECK-NEXT:   DW_AT_producer ("{{.*}}clang version
// CHECK-NEXT:   DW_AT_language (DW_LANG_C_plus_plus{{.*}})
// CHECK-NEXT:   DW_AT_name ("{{.*}}host.cc")
// CHECK:      DW_AT_name ("get")
// CHECK:      DW_TAG_formal_parameter
// CHECK:        DW_AT_name ("this")
// CHECK:        DW_AT_artificial (true)
