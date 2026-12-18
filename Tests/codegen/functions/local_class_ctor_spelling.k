// A local class's constructors are spelled as constructors under the
// hoisted name of the class, not as `void Counter(...)` methods.
//
// RUN: { %kairo %s --print-cxx 2>&1 || true; } | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe; test $? -eq 7
//
// CHECK: class __kairo_local_{{[0-9]+}}_{{[0-9]+}}_Counter {
// CHECK-NOT: void Counter
// CHECK: __kairo_local_{{[0-9]+}}_{{[0-9]+}}_Counter(signed int start)

fn main() -> i32 {
    class Counter {
        pub var n: i32 = 5
        fn Counter(self) { }
        fn Counter(self, start: i32) { self.n = start }
        fn get(const self) -> i32 { return self.n }
    }

    var c = Counter(3)
    var d = Counter()
    return c.get() + d.get() - 1
}
