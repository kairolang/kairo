// Two generic definitions of one signature, one return type and one set of
// constraints are one template, so the second is a redefinition whether or
// not anything calls it (functions-declarations.mdx, Signature matching). A
// member or an extension member is R041E, as a non-generic one is.

interface Loud  { fn shout(const self) -> i32 }
interface Quiet { fn hush(const self) -> i32 }

fn <T> same(x: T) -> i32 { return 1 }
fn <T> same(x: T) -> i32 { return 2 }

fn <T> renamed(x: T) -> i32 { return 1 }
fn <U> renamed(x: U) -> i32 { return 2 }

fn <T> parens(x: T) -> i32 requires T impl Loud && sizeof T == 4 { return 1 }
fn <U> parens(x: U) -> i32 requires ((U impl Loud) and (sizeof(U) == 4)) { return 2 }

fn <T> grouped(x: T) -> i32 requires T impl Loud && T impl Quiet && sizeof T == 4 { return 1 }
fn <T> grouped(x: T) -> i32 requires ((T impl Loud && T impl Quiet) && (sizeof T == 4)) { return 2 }

fn <T> across(x: T) -> i32 requires T impl Loud && sizeof T == 4 { return 1 }
fn <T> across(x: T) -> i32 requires sizeof T == 4 && T impl Loud { return 2 }

fn <T impl Loud> inline_bound(x: T) -> i32 { return 1 }
fn <T> inline_bound(x: T) -> i32 requires T impl Loud { return 2 }

class Cell {
    var v: i32

    fn Cell(self) { }
    fn <T> Cell(self, x: T) { }
    fn <U> Cell(self, x: U) { }

    fn <T> put(self, x: T) -> i32 { return 1 }
    fn <U> put(self, x: U) -> i32 { return 2 }

    fn <T> get(self, x: T) -> i32 { return 1 }
    fn <T> get(const self, x: T) -> i32 { return 2 }
}

fn <T> op + (a: Cell, b: T) -> i32 { return 1 }
fn <U> op + (a: Cell, b: U) -> i32 { return 2 }

struct Plain { var v: i32 }

extend Plain {
    fn <T> one_block(self, x: T) -> i32 { return 1 }
    fn <U> one_block(self, x: U) -> i32 { return 2 }
    fn <T> two_blocks(self, x: T) -> i32 { return 1 }
}

extend Plain {
    fn <U> two_blocks(self, x: U) -> i32 { return 2 }
}

struct <V> Holder { var v: V }

extend <V> Holder<V> {
    fn <T> held(self, x: T) -> i32 { return 1 }
}

extend <W> Holder<W> {
    fn <U> held(self, x: U) -> i32 { return 2 }
}

fn main() -> i32 { return 0 }

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG-DAG: {{.*}}:10:1: error [R029E]: redefinition of 'same'
// DIAG-DAG: {{.*}}:9:1: note [R029N]: previous definition of 'same' is here
// DIAG-DAG: {{.*}}:13:1: error [R029E]: redefinition of 'renamed'
// DIAG-DAG: {{.*}}:12:1: note [R029N]: previous definition of 'renamed' is here
// DIAG-DAG: {{.*}}:16:1: error [R029E]: redefinition of 'parens'
// DIAG-DAG: {{.*}}:15:1: note [R029N]: previous definition of 'parens' is here
// DIAG-DAG: {{.*}}:19:1: error [R029E]: redefinition of 'grouped'
// DIAG-DAG: {{.*}}:18:1: note [R029N]: previous definition of 'grouped' is here
// DIAG-DAG: {{.*}}:22:1: error [R029E]: redefinition of 'across'
// DIAG-DAG: {{.*}}:21:1: note [R029N]: previous definition of 'across' is here
// DIAG-DAG: {{.*}}:25:1: error [R029E]: redefinition of 'inline_bound'
// DIAG-DAG: {{.*}}:24:1: note [R029N]: previous definition of 'inline_bound' is here
// DIAG-DAG: {{.*}}:32:5: error [R041E]: class member '<ctor>' cannot be redeclared
// DIAG-DAG: {{.*}}:31:5: note [R041N]: previous declaration is here
// DIAG-DAG: {{.*}}:35:5: error [R041E]: class member 'put' cannot be redeclared
// DIAG-DAG: {{.*}}:34:5: note [R041N]: previous declaration is here
// DIAG-DAG: {{.*}}:38:5: error [R041E]: class member 'get' cannot be redeclared
// DIAG-DAG: {{.*}}:37:5: note [R041N]: previous declaration is here
// DIAG-DAG: {{.*}}:42:1: error [R029E]: redefinition of 'op +'
// DIAG-DAG: {{.*}}:41:1: note [R029N]: previous definition of 'op +' is here
// DIAG-DAG: {{.*}}:48:5: error [R041E]: class member 'one_block' cannot be redeclared
// DIAG-DAG: {{.*}}:47:5: note [R041N]: previous declaration is here
// DIAG-DAG: {{.*}}:53:5: error [R041E]: class member 'two_blocks' cannot be redeclared
// DIAG-DAG: {{.*}}:49:5: note [R041N]: previous declaration is here
// DIAG-DAG: {{.*}}:63:5: error [R041E]: class member 'held' cannot be redeclared
// DIAG-DAG: {{.*}}:59:5: note [R041N]: previous declaration is here
