// A generic class's members defined out of line, as
// language/classes-out-of-line.mdx (Generic classes) writes them: the
// class's type parameters declared again after `fn`, the class name with
// its arguments (`fn <T> Vec<T>::push`). `T` there is the class's own, so
// the definition matches its in-class declaration and runs. A parameter the
// method declares itself follows the class's in the list
// (`fn <T, U> Vec<T>::first_as`); a class with two parameters names both.

class <T> Vec {
    var data: [T; 4]
    var len:  usize

    pub fn Vec(self, fill: T) {
        self.data = [fill, fill, fill, fill]
        self.len  = 0
    }

    pub fn push(self, value: T)
    pub fn get(const self, i: usize) -> T
    pub fn size(const self) -> usize
    pub fn <U> first_as(const self, u: U) -> U
}

fn <T> Vec<T>::push(self, value: T) {
    var slot: T = value
    self.data[self.len] = slot
    self.len += 1
}

fn <T> Vec<T>::get(const self, i: usize) -> T = self.data[i]

fn <T> Vec<T>::size(const self) -> usize = self.len

fn <T, U> Vec<T>::first_as(const self, u: U) -> U = u

class <A, B> Pair {
    var a: A
    var b: B

    pub fn Pair(self, a: A, b: B) {
        self.a = a
        self.b = b
    }

    pub fn second(const self) -> B
}

fn <A, B> Pair<A, B>::second(const self) -> B {
    return self.b
}

fn main() -> i32 {
    var v = Vec<i32>(0)
    v.push(40)
    v.push(2)
    var p = Pair<bool, i32>(true, 5)
    return v.get(0) + v.get(1) + (v.size() as i32) + p.second() + v.first_as<i32>(1) // 42 + 2 + 5 + 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=TC --allow-empty
// TC-NOT: {{error|Internal Compiler Error}}
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 50
