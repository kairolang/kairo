// A member call left to each instance because its argument is dependent, on
// a receiver that holds another such call: the inner one is written first,
// and the outer member is still the instance's to pick.

ffi "c++" import "vector";

class A {
    pub var n: i32
    fn first(self) -> unsafe *A { return unsafe (&self) }
}

fn pick(@inout v: cxx::std::vector<unsafe *A>, k: i32) -> *cxx::std::vector<unsafe *A> {
    return &v
}

fn <T: type> ring(d: unsafe *T, @inout v: cxx::std::vector<unsafe *A>, @inout w: cxx::std::vector<unsafe *A>) {
    var cur = d->first()
    ({ w.push_back(unsafe (cur as unsafe *A)); pick(&v, 0) })->push_back(unsafe (cur as unsafe *A))
    pick(&v, ({ w.push_back(unsafe (cur as unsafe *A)); 3 }))->push_back(unsafe (cur as unsafe *A))
}

fn main() -> i32 {
    var a = A{n: 1}
    var v: cxx::std::vector<unsafe *A>
    var w: cxx::std::vector<unsafe *A>
    ring<A>(unsafe (&a), &v, &w)
    return (v.size() * 10 + w.size()) as i32
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 22
