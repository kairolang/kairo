// The C++ allocation operators of a program with handlers: a null block
// asks the program's `@handler(oom)` first and allocates again for as long as
// it answers true; false goes to the program's `@handler(crash)` with the
// out-of-memory message, in place of the runtime's crash entry.
import builtin::base::alloc::*

pub class Point {
    var x: i32
    pub fn Point(self, x: i32) { self.x = x }
}

@handler(oom)
fn on_oom(size: usize, align: usize) -> bool {
    return false
}

@handler(crash)
fn on_crash(msg: *const u8, len: usize, code: i32) -> ! {
    while true { }
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %kairo %s --type-check-only --emit-headers %t.d/h
// RUN: tr -d '[:space:]' < %t.d/h/cxx_ops_header.hh | %FileCheck %s
// CHECK: extern"C"{{\[\[}}noreturn{{\]\]}}voidkairo_crash_handler(
// CHECK: extern"C"boolkairo_oom_handler(
// CHECK: inlinevoid*__kairo_cxx_got(unsignedchar*p,decltype(sizeof(0))n,decltype(sizeof(0))a,boolnothrow)noexcept{while(
// CHECK-SAME: if(!::kairo_oom_handler(n,a))::kairo_crash_handler(
// CHECK-SAME: p=::kairo_global_alloc(n,a);}returnp;}
// CHECK: classPoint{public:__attribute__((exclude_from_explicit_instantiation))staticvoid*operatornew(decltype(sizeof(0))n){return::__kairo_cxx_got(::kairo_global_alloc(n?n:1,alignof(Point)),n?n:1,alignof(Point),false);}
// CHECK-SAME: staticvoid*operatornew(decltype(sizeof(0))n,const::std::nothrow_t&)noexcept{return::__kairo_cxx_got(::kairo_global_alloc(n?n:1,alignof(Point)),n?n:1,alignof(Point),true);}
// CHECK-NOT: kairo_rt_crash
