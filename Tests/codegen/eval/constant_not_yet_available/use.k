// A compile-time body that evaluates a module `eval` constant where it is
// defined is compiled before the constant is. The error names the constant,
// labels its read and gives the way out, for a direct call, for an `eval`
// local, for an `eval` field and for an imported constant. Where a called
// function reads it, the label names that function. A C++ `extern` constant
// has no value to wait for, so it keeps the backend's message.

ffi "c++" import "ext.h"

import self::lib

eval fn twice(x: i32) -> i32 {
    return x * 2
}

eval ROWS = 4

eval(maybe) fn call_reads() -> i32 {
    return twice(ROWS)
}

eval fn local_reads() -> i32 {
    eval X = twice(ROWS)
    return X
}

class Table {
    pub eval COLS: i32 = twice(2)
}

eval(maybe) fn field_reads() -> i32 {
    return twice(Table::COLS)
}

eval(maybe) fn import_reads() -> i32 {
    return twice(lib::WIDTH)
}

eval fn extern_reads() -> i32 {
    eval Y = host_rows()
    return Y
}

eval(maybe) fn reads_rows(n: i32) -> i32 {
    return n + ROWS
}

eval(maybe) fn <T> generic_reads(x: T) -> i32 {
    return reads_rows(1) + ROWS
}

eval(maybe) fn through() -> i32 {
    return twice(reads_rows(1))
}

eval(maybe) fn through_two() -> i32 {
    return twice(generic_reads(1))
}

fn main() -> i32 {
    return call_reads() + local_reads() + field_reads() + import_reads() + extern_reads() + through() + through_two()
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: { %kairo %s -o %t.exe 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: use.k:19:18: error [SC001E]: the constant 'ROWS' is not available yet where this code is compiled
// CHECK-DAG: use.k:23:20: error [SC001E]: the constant 'ROWS' is not available yet where this code is compiled
// CHECK-DAG: use.k:16:6: note [{{.*}}]: 'ROWS' is declared here
// CHECK-DAG: return the value itself from an 'eval fn' and call that instead of reading 'ROWS'
// CHECK-DAG: use.k:32:25: error [SC001E]: the constant 'COLS' is not available yet where this code is compiled
// CHECK-DAG: use.k:28:14: note [{{.*}}]: 'COLS' is declared here
// CHECK-DAG: use.k:36:23: error [SC001E]: the constant 'WIDTH' is not available yet where this code is compiled
// CHECK-DAG: lib.k:2:10: note [{{.*}}]: 'WIDTH' is declared here
// CHECK-DAG: use.k:40:10: error [CL001E]: constexpr variable 'Y' must be initialized by a constant expression
// CHECK-DAG: initializer of 'HOST_ROWS' is unknown
//
// The label shows in the long form only: the innermost function is named.
// RUN: { %kairo %s -o %t.exe --error-format=pretty 2>&1 || true; } | %FileCheck %s --check-prefix=LABEL
// LABEL-NOT: through '
// LABEL: use.k:53:13
// LABEL: through 'reads_rows', which reads 'ROWS'
// LABEL: use.k:57:13
// LABEL: through 'reads_rows', which reads 'ROWS'
