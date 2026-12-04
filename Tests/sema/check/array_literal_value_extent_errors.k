// A list literal that is a fixed array whose extent is a value parameter
// is counted at each instance, once the extent is known: too many or too
// few elements is SC079E at the use that makes the instance, with a note
// at the literal and one per instantiation hop. An instance whose extent
// the literal fills is fine.

class <eval N: usize> A {
    pub var a: [i32; N] = [1, 2, 3]
}

class <eval N: usize> B {
    pub var b: [i32; N + 1] = [1, 2]
}

fn <eval N: usize> f() -> i32 {
    var x: [[i32; N]; 2] = [[1, 2], [3, 4]]
    return x[1][0]
}

fn <eval M: usize> g() -> i32 {
    var a = A<M>()
    return a.a[0]
}

fn main() -> i32 {
    var ok   = A<3>()
    var big  = A<2>()
    var b    = B<2>()
    var b_ok = B<1>()
    return ok.a[0] + big.a[0] + b.b[0] + b_ok.b[0] + f<2>() + f<3>() + g<4>()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck --input-file=%t.out %s --check-prefix=BIG
// RUN: %FileCheck --input-file=%t.out %s --check-prefix=PLUS
// RUN: %FileCheck --input-file=%t.out %s --check-prefix=FN
// RUN: %FileCheck --input-file=%t.out %s --check-prefix=HOP
// RUN: grep -c "error \[" %t.out | %FileCheck %s --check-prefix=COUNT
// COUNT: {{^}}5{{$}}

// BIG: array_literal_value_extent_errors.k:27:{{[0-9]+}}: error [SC079E]: array literal has 3 element(s), but '[i32; 2]' needs 2
// BIG-NEXT: array_literal_value_extent_errors.k:8:27: note [I900N]: this literal is '{{.*}}', which is '[i32; 2]' in 'A<2>'

// PLUS: array_literal_value_extent_errors.k:28:{{[0-9]+}}: error [SC079E]: array literal has 2 element(s), but '[i32; 3]' needs 3
// PLUS-NEXT: array_literal_value_extent_errors.k:12:31: note [I900N]: this literal is '{{.*}}', which is '[i32; 3]' in 'B<2>'

// FN: array_literal_value_extent_errors.k:30:{{[0-9]+}}: error [SC079E]: array literal has 2 element(s), but '[i32; 3]' needs 3
// FN-NEXT: array_literal_value_extent_errors.k:16:29: note [I900N]: this literal is '{{.*}}', which is '[i32; 3]' in 'f<3>'
// FN: array_literal_value_extent_errors.k:30:{{[0-9]+}}: error [SC079E]: array literal has 2 element(s), but '[i32; 3]' needs 3
// FN-NEXT: array_literal_value_extent_errors.k:16:37: note [I900N]: this literal is '{{.*}}', which is '[i32; 3]' in 'f<3>'

// HOP: array_literal_value_extent_errors.k:30:{{[0-9]+}}: error [SC079E]: array literal has 3 element(s), but '[i32; 4]' needs 4
// HOP-NEXT: array_literal_value_extent_errors.k:8:27: note [I900N]: this literal is '{{.*}}', which is '[i32; 4]' in 'A<4>'
// HOP-NEXT: array_literal_value_extent_errors.k:21:{{[0-9]+}}: note [I900N]: in instantiation of 'A<4>' required here

// RUN: rm -rf %t.d
// RUN: { %kairo %s -o %t.exe --cache-dir %t.d 2>&1 || true; } | %FileCheck %s --check-prefix=BUILD
// BUILD-NOT: CL001E
// BUILD: error [SC079E]
