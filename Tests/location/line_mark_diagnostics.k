// `@line(N)` gives the next source line the number N and `@file("path")`
// names the file reported for the lines after it, in every diagnostic format.
// Each holds until the next one; an edit (`fix-it:`) keeps its real place.
fn before() -> i32 { return missing_zero }

@file("inputs/line_mark.in")
@line(3)
fn first() -> i32 { return missing_one }

@line(6)
fn second() -> i32 { return missing_two }

@file("inputs/not_there.in")
@line(41)
fn third() -> i32 {
    @line(70)
    return missing_three
}

fn main() -> i32 { return missing_four }

// --- lit wiring -----------------------------------------------------------
// RUN: cd %S && { %kairo line_mark_diagnostics.k --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=BASIC
// RUN: cd %S && { %kairo line_mark_diagnostics.k --type-check-only --error-format=json 2>&1 || true; } | %FileCheck %s --check-prefix=JSON
// RUN: cd %S && { %kairo line_mark_diagnostics.k --type-check-only --error-format=pretty --no-color 2>&1 || true; } | %FileCheck %s --check-prefix=PRETTY --strict-whitespace
// BASIC-DAG: line_mark_diagnostics.k:4:29: error [R020E]: use of undeclared identifier 'missing_zero'
// BASIC-DAG: inputs/line_mark.in:3:28: error [R020E]: use of undeclared identifier 'missing_one'
// BASIC-DAG: inputs/line_mark.in:6:29: error [R020E]: use of undeclared identifier 'missing_two'
// BASIC-DAG: inputs/not_there.in:70:12: error [R020E]: use of undeclared identifier 'missing_three'
// BASIC-DAG: inputs/not_there.in:73:27: error [R020E]: use of undeclared identifier 'missing_four'
// JSON-DAG: "file":"{{[^"]*}}inputs/line_mark.in","line":3,"col":28,"severity":"error","code":"R020E"
// JSON-DAG: "file":"{{[^"]*}}inputs/not_there.in","line":70,"col":12,"severity":"error","code":"R020E"
//
// The text is the named file's where that can be read, the file's own lines
// under their reported numbers where it cannot: none from above the directive.
// PRETTY: error @ {{.*}}inputs/line_mark.in:3:28
// PRETTY-NEXT: {{^}}    1 | // the generator's input{{$}}
// PRETTY-NEXT: {{^}}    2 | func first{{$}}
// PRETTY-NEXT: {{^}}    3 |     body missing_one{{$}}
// PRETTY: error @ {{.*}}inputs/line_mark.in:6:29
// PRETTY-NEXT: {{^}}    5 | func second{{$}}
// PRETTY-NEXT: {{^}}    6 |     body missing_two + 1{{$}}
// PRETTY: error @ {{.*}}inputs/not_there.in:70:12
// PRETTY-NEXT: {{^}}   70 |     return missing_three{{$}}
// PRETTY-NEXT: {{^}}      |            ^^^^^^^^^^^^^{{$}}
// PRETTY: error @ {{.*}}inputs/not_there.in:73:27
// PRETTY-NEXT: {{^}}   71 | }{{$}}
