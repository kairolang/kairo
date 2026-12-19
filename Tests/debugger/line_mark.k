// The line table and the declarations of the debug info follow `@line` and
// `@file`: a function under them is in the named file at the reported lines,
// and the object is compiled again when only the directives change.
fn plain(x: i32) -> i32 {
    return x * 3
}

@file("gen/shape.in")
@line(700)
fn marked(x: i32) -> i32 {
    return x + 1
}

fn main() -> i32 { return marked(plain(1)) }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: dwarfdump
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: cp %s %t.d/m.k && cd %t.d && %kairo m.k -g -O0 -c -o one.o --cache-dir c
// RUN: %dwarfdump --debug-line %t.d/one.o | %FileCheck %s --check-prefix=ONE
// RUN: %dwarfdump --regex --name='^(.*::)?marked$' %t.d/one.o | %FileCheck %s --check-prefix=DECL
// RUN: %dwarfdump --regex --name='^(.*::)?plain$' %t.d/one.o | %FileCheck %s --check-prefix=PLAIN
// RUN: sed -i.bak 's/^@line(700)/@line(800)/' %t.d/m.k
// RUN: cd %t.d && %kairo m.k -g -O0 -c -o two.o --cache-dir c
// RUN: %dwarfdump --debug-line %t.d/two.o | %FileCheck %s --check-prefix=TWO
// ONE: name: "{{.*}}shape.in"
// ONE: {{^0x[0-9a-f]+ +}}701 {{.*}}is_stmt
// TWO: {{^0x[0-9a-f]+ +}}801 {{.*}}is_stmt
// DECL: DW_AT_decl_file ("{{.*}}gen{{[/\\]}}shape.in")
// DECL: DW_AT_decl_line (700)
// PLAIN: DW_AT_decl_file ("{{.*}}m.k")
// PLAIN: DW_AT_decl_line (4)
