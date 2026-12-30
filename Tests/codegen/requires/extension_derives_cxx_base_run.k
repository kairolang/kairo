// The bases of a class from C++ are not all read, so a call that an extension's
// 'derives' test over one admits is made: the class itself, a partial
// specialization, a pack of bases, and a class that has one as a base two levels up

ffi "c++" import "type_traits"
ffi "c++" import "inputs/partial_base.hh"
import std::io::println

class Same derives cxx::std::is_same<i32, i32> { pub fn Same(self) { } }

class Below derives Same { pub fn Below(self) { } }

class <T> Box { pub fn Box(self) { } }

extend <T> Box<T> requires T derives cxx::std::true_type {
    pub fn f(const self) -> i32 { return 1 }
}

extend <T> Box<T> requires T derives part::Root {
    pub fn g(const self) -> i32 { return 2 }
}

fn main() -> i32 {
    // CHECK: {{^}}1 1{{$}}
    println(f"{Box<cxx::std::is_same<i32, i32>>().f()} {Box<cxx::std::is_integral<i32>>().f()}")
    // CHECK-NEXT: {{^}}1 1{{$}}
    println(f"{Box<Same>().f()} {Box<Below>().f()}")
    // CHECK-NEXT: {{^}}2 2{{$}}
    println(f"{Box<part::Pointer<*i32>>().g()} {Box<part::Mix<part::Root>>().g()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe && %t.exe | %FileCheck %s
