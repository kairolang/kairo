// A definition and its forward declaration state the same constraints, every
// conjunct of them (functions-declarations.mdx, Signature matching): value
// predicates as well as bounds, with parameters matched by position.

interface Loud  { fn shout(const self) -> i32 }
interface Quiet { fn hush(const self) -> i32 }

fn <T> size(x: T) -> i32 requires T impl Loud && sizeof T == 4
fn <T> size(x: T) -> i32 requires T impl Loud && sizeof T == 8 { return 1 }

fn <T> dropped(x: T) -> i32 requires sizeof T == 4
fn <T> dropped(x: T) -> i32 { return 1 }

fn <T> added(x: T) -> i32
fn <T> added(x: T) -> i32 requires sizeof T == 4 { return 1 }

fn <T, U> swapped(a: T, b: U) -> i32 requires sizeof T == 4
fn <T, U> swapped(a: T, b: U) -> i32 requires sizeof U == 4 { return 1 }

fn <T> negated(x: T) -> i32 requires !(T impl Loud)
fn <T> negated(x: T) -> i32 requires !(T impl Quiet) { return 1 }

fn plain(x: i32) -> i32 requires true
fn plain(x: i32) -> i32 requires false { return 1 }

class Cell {
    fn <U> at(self, x: U) -> i32 requires sizeof U == 4
}

fn <U> Cell::at(self, x: U) -> i32 requires sizeof U == 8 { return 1 }

class <T> Box {
    var v: T
    fn width(self) -> i32 requires sizeof T == 4
}

fn <T> Box<T>::width(self) -> i32 requires sizeof T == 8 { return 1 }

fn main() -> i32 { return 0 }

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG-DAG: {{.*}}:9:1: error [R061E]: 'size' redeclared with a different 'requires' clause; a declaration and its definition must state the same constraints
// DIAG-DAG: {{.*}}:8:1: note [R061N]: previously declared here
// DIAG-DAG: {{.*}}:12:1: error [R061E]: 'dropped' redeclared with a different 'requires' clause; a declaration and its definition must state the same constraints
// DIAG-DAG: {{.*}}:11:1: note [R061N]: previously declared here
// DIAG-DAG: {{.*}}:15:1: error [R061E]: 'added' redeclared with a different 'requires' clause; a declaration and its definition must state the same constraints
// DIAG-DAG: {{.*}}:14:1: note [R061N]: previously declared here
// DIAG-DAG: {{.*}}:18:1: error [R061E]: 'swapped' redeclared with a different 'requires' clause; a declaration and its definition must state the same constraints
// DIAG-DAG: {{.*}}:17:1: note [R061N]: previously declared here
// DIAG-DAG: {{.*}}:21:1: error [R061E]: 'negated' redeclared with a different 'requires' clause; a declaration and its definition must state the same constraints
// DIAG-DAG: {{.*}}:20:1: note [R061N]: previously declared here
// DIAG-DAG: {{.*}}:24:1: error [R061E]: 'plain' redeclared with a different 'requires' clause; a declaration and its definition must state the same constraints
// DIAG-DAG: {{.*}}:23:1: note [R061N]: previously declared here
// DIAG-DAG: {{.*}}:30:1: error [R061E]: 'at' redeclared with a different 'requires' clause; a declaration and its definition must state the same constraints
// DIAG-DAG: {{.*}}:27:5: note [R061N]: previously declared here
// DIAG-DAG: {{.*}}:37:1: error [R061E]: 'width' redeclared with a different 'requires' clause; a declaration and its definition must state the same constraints
// DIAG-DAG: {{.*}}:34:5: note [R061N]: previously declared here
