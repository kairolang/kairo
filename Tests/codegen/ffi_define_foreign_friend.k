ffi "c++" import "ffi_define_foreign_friend.h"
ffi "c" import "stdlib.h" as c

fn lib::plain(x: i32) -> i32 = boom(x)
fn lib::item(it: Item) -> i32 = boom(it.v)
fn lib::sure(x: i32) -> i32 = boom(x)
fn lib::maybe(x: i32) -> i32 = boom(x)
fn lib::W::get(const self, x: i32) -> i32 = boom(x)
fn lib::W::keep(const self, x: i32) -> i32 = boom(x)
fn lib::W::op +(const self, x: i32) -> i32 = boom(x)
static fn lib::W::make(x: i32) -> i32 = boom(x)
static fn lib::W::hold(x: i32) -> i32 = boom(x)

pub class P {
    var a: i32
    pub fn P(self, a: i32) { self.a = a }
}

fn main() -> i32 {
    if c::getenv("FREE") != &null { return abort_free() }
    if c::getenv("MEMBER") != &null { return abort_member() }
    if c::getenv("STATIC") != &null { return abort_static() }
    return check()
}

// --- lit wiring -----------------------------------------------------------
// A Kairo definition of a header's function has the header's exception
// specification, whatever else its file holds: an exception leaves one
// declared without `noexcept` (a free function, a method, a static, an
// operator) and reaches the C++ caller, and ends the program in one declared
// `noexcept`. The class's friend lines repeat the header's declarations,
// parameter types included.
//
// RUN: { %kairo %s --print-ir-no-deps -o /dev/null 2>/dev/null || true; } | %FileCheck %s --check-prefix=IR
// IR-DAG: friend signed int( ::lib::plain)(signed int x);
// IR-DAG: friend signed int( ::lib::item)({{const ?::Item ?& ?it}});
// IR-DAG: friend signed int( ::lib::sure)(signed int x) noexcept;
// IR-DAG: friend signed int( ::lib::maybe)(signed int x);
// IR-DAG: friend signed int( ::lib::W::make)(signed int x);
// IR-DAG: friend signed int( ::lib::W::hold)(signed int x) noexcept;
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s %S/ffi_define_foreign_friend_host.cc -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: env FREE=1 not --crash %t.exe
// RUN: env MEMBER=1 not --crash %t.exe
// RUN: env STATIC=1 not --crash %t.exe
