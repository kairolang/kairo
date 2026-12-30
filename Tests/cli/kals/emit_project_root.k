// A project folder inside another project is its own root once it has a
// kairo_compile.json: opened as the workspace, kals names its modules from
// there, as the compiler run in that folder does. Driven by
// inputs/emit_project_root.py over a scripted LSP session

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t && mkdir -p %t/outer/nested
// RUN: echo 'fn main() { }' > %t/outer/main.k
// RUN: echo '{"version":1,"entries":[{"entry":"main.k"}]}' > %t/outer/kairo_compile.json
// RUN: echo 'pub fn one() -> i32 { return 1 }' > %t/outer/nested/middle.k
// RUN: printf 'import middle\n\nfn main() -> i32 {\n    return middle::one() - 1\n}\n' > %t/outer/nested/main.k
// RUN: cd %t/outer/nested && %kairo_bin main.k --emit-project
// RUN: python3 %S/inputs/emit_project_root.py %lsp_dev %kals %t/outer/nested | %FileCheck %s
// CHECK: middle: module middle
// CHECK-NEXT: clean shutdown: yes
