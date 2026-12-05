// Two partial specializations of one primary with one pattern. Over
// renamed parameters (`<X> U<*X>` and `<Y> U<*Y>`) they are one partial
// defined twice: R029E at the second. Patterns that differ only in pointer
// safety (`<X> V<*X>` and `<X> V<unsafe *X>`) are two partials to Kairo and
// one to the backend, which spells both pointer kinds alike: R052E at the
// second, with a note at the first. Patterns that differ in a way the
// backend keeps (`*const X`, `unsafe **X`), that only overlap (`W<*A, B>`
// and `W<A, *B>`, ordered at each use), or whose bounds differ
// (`Two`) stay accepted.

interface Named {
    fn name(const self) -> i32
}

interface Measured {
    fn size(const self) -> i32
}

class <T> V { pub var x: i32 }
class <X> V<*X> { pub var y: i32 }
class <X> V<*const X> { pub var y: i32 }
class <X> V<unsafe **X> { pub var y: i32 }
class <Y> V<unsafe *Y> { pub var z: i32 }

class <T> U { pub var x: i32 }
class <X> U<*X> { pub var y: i32 }
class <Y> U<*Y> { pub var z: i32 }

class <T, S> W { pub var x: i32 }
class <A, B> W<*A, B> { pub var y: i32 }
class <A, B> W<A, *B> { pub var y: i32 }

struct <T> Two { var prim: i32 }
struct <T impl Named> Two<*T> { var named: i32 }
struct <T impl Measured> Two<*T> { var sized: i32 }
struct <T> Two<*T> { var plain: i32 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: partial_spec_twins.k:23:1: error [R052E]: 'V<*X>' and 'V<unsafe *X>' are the same C++ specialization on this target
// CHECK-DAG: partial_spec_twins.k:20:1: note [R052N]: 'V<*X>' declared here
// CHECK-DAG: partial_spec_twins.k:27:1: error [R029E]: redefinition of partial specialization 'U<*Y>'
// CHECK-DAG: partial_spec_twins.k:26:1: note [R029N]: previous definition of 'U<*X>' is here
