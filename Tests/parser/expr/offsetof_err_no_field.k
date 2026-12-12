// `offsetof` needs a field: nothing after it is S052E, and an operand
// that reaches no field (a name, a `::` path) is S054E at the operand,
// with a note at the keyword. The parse goes on after each.

fn f() {
    var b = offsetof x
    var c = offsetof m::C
    var a = offsetof
    var d = 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --syntax-only 2>&1 || true; } | %FileCheck %s --check-prefix=ERR
// ERR-DAG: offsetof_err_no_field.k:6:22: error [S054E]: 'offsetof' takes a field: write 'offsetof S.field' or 'offsetof p->field'
// ERR-DAG: offsetof_err_no_field.k:6:13: note [I900N]: the 'offsetof' it belongs to
// ERR-DAG: offsetof_err_no_field.k:7:22: error [S054E]: 'offsetof' takes a field: write 'offsetof S.field' or 'offsetof p->field'
// ERR-DAG: offsetof_err_no_field.k:8:13: error [S052E]: expected a field after 'offsetof': write 'offsetof S.field' or 'offsetof p->field'
// ERR-NOT: offsetof_err_no_field.k:9:
