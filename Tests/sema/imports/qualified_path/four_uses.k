// The fourth use of one module by its full path, with no import of it, is
// R079W: at that use, a note at each earlier one, and a fix-it that adds
// the import and shortens every use to the module's own name.

fn main() -> i32 {
    std::io::println("a")
    std::io::println("b")
    std::io::print("c")
    std::io::println("d")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only 2>&1 \
// RUN:   | %FileCheck %s --implicit-check-not="error [" --implicit-check-not="warning ["
// CHECK: four_uses.k:9:5: warning [R079W]: 'std::io' is named by its full path 4 times in this file, with no import of it
// CHECK: fix-it:"{{.*}}four_uses.k":{3:{{[0-9]+}}-3:{{[0-9]+}}}:"\n\nimport std::io"
// CHECK: fix-it:"{{.*}}four_uses.k":{6:5-6:10}:""
// CHECK: fix-it:"{{.*}}four_uses.k":{7:5-7:10}:""
// CHECK: fix-it:"{{.*}}four_uses.k":{8:5-8:10}:""
// CHECK: fix-it:"{{.*}}four_uses.k":{9:5-9:10}:""
// CHECK: four_uses.k:6:5: note [R079N]: named by its full path here
// CHECK: four_uses.k:7:5: note [R079N]: named by its full path here
// CHECK: four_uses.k:8:5: note [R079N]: named by its full path here
// CHECK-NOT: R079
