// '@packed' does not reach a field of record type on every target: clang's
// Itanium layout packs a class member only when it is POD, and a Kairo record
// with a number field is not. SC518W says so at the field, once for a record
// and once for an instance of a generic one, with the size the record has and
// the size it would have packed. The Darwin and Microsoft layouts pack such a
// field, so nothing is reported there. Everything beside the reported records
// is packed on every target, or is not '@packed'

ffi "c" import "packed_member_cpt.h"

struct Inner { var a: u8; var b: u32 }
class Ctor { pub var a: i32; pub fn Ctor(self) { self.a = 1 } }
enum E { A { v: i32 }, B }
struct <T> Pair { var a: u8; var b: T }
class Base { pub var k: u8 = 0 }
struct HasTup { var t: (u8, u32) }
struct HasBits { @fieldwidth(3) var f: u32 }
struct LowBits { @fieldwidth(3) var f: u8 }
@packed struct PackBits { @fieldwidth(3) var f: u32 }

// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:36: warning [SC518W]: field 'i' is not packed on this target: 'Rec' is 12 bytes; packed, it would be 9
@packed struct Rec { var x: u8;    var i: Inner }
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:36: warning [SC518W]: field 'i' is not packed on this target: 'One' is 12 bytes; packed, it would be 9
@pack(1) struct One { var x: u8;   var i: Inner }
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:36: warning [SC518W]: field 'c' is not packed on this target: 'Cls' is 8 bytes; packed, it would be 5
@packed struct Cls { var x: u8;    var c: Ctor }
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:36: warning [SC518W]: field 'n' is not packed on this target: 'Nul' is 12 bytes; packed, it would be 9
@packed struct Nul { var x: u8;    var n: i32? }
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:36: warning [SC518W]: field 'e' is not packed on this target: 'Adt' is 12 bytes; packed, it would be 9
@packed struct Adt { var x: u8;    var e: E = E::B }
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:36: warning [SC518W]: field 't' is not packed on this target: 'Tup' is 12 bytes; packed, it would be 9
@packed struct Tup { var x: u8;    var t: (u8, u32) }
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:36: warning [SC518W]: field 's' is not packed on this target: 'Str' is 24 bytes; packed, it would be 17
@packed struct Str { var x: u8;    var s: string }
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:36: warning [SC518W]: field 'l' is not packed on this target: 'Lst' is 24 bytes; packed, it would be 17
@packed struct Lst { var x: u8;    var l: [i32] }
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:36: warning [SC518W]: field 'p' is not packed on this target: 'Gen' is 12 bytes; packed, it would be 9
@packed struct Gen { var x: u8;    var p: Pair<u32> }
// The first field fills its alignment: only the end of the record tells
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:24: warning [SC518W]: field 'i' is not packed on this target: 'Tail' is 12 bytes; packed, it would be 9
@packed struct Tail  { var i: Inner; var x: u8 }
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:24: warning [SC518W]: field 'i' is not packed on this target: 'Only' is aligned to 4; packed, it would be aligned to 1
@packed struct Only  { var i: Inner }
// Of two such fields the first is named
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:36: warning [SC518W]: field 'i' is not packed on this target: 'Two' is 20 bytes; packed, it would be 17
@packed struct Two { var x: u8;    var i: Inner; var j: Inner }
// The record's own '@align' hides it in the size
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:46: warning [SC518W]: field 'i' is not packed on this target: 'Al' has a field at offset 4; packed, that field would be at 1
@packed @align(4) struct Al { var x: u8;     var i: Inner; var j: Inner }
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:52: warning [SC518W]: field 'i' is not packed on this target: 'Der' is 12 bytes; packed, it would be 9
@packed class Der derives Base {               pub var i: Inner = Inner {} }

// A record that holds a tuple is measured like any other
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:36: warning [SC518W]: field 'h' is not packed on this target: 'Deep' is 12 bytes; packed, it would be 9
@packed struct Deep { var x: u8;   var h: HasTup }
// Beside a bit-field the field is known and the size of the record is not
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:76: warning [SC518W]: field 'i' is not packed on this target: the size of 'Bits' is not known here
@packed struct Bits { @fieldwidth(3) var f: u8; @fieldwidth(5) var g: u8;  var i: Inner }
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:36: warning [SC518W]: field 'h' is not packed on this target: 'InBits' is 8 bytes; packed, it would be 5
@packed struct InBits { var x: u8; var h: HasBits }

// One warning for each instance that has such a field
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+2]]:36: warning [SC518W]: field 'v' is not packed on this target: 'Box<Inner>' is 12 bytes; packed, it would be 9
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:36: warning [SC518W]: field 'v' is not packed on this target: 'Box<Pair<u64>>' is 24 bytes; packed, it would be 17
@packed struct <T> Box { var x: u8;var v: T }
// LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:38: warning [SC518W]: field 'v' is not packed on this target: 'Nest<u32>' is 12 bytes; packed, it would be 9
@packed struct <T> Nest { var x: u8; var v: Pair<T> }

@packed struct Prim  { var x: u8; var y: u32; var z: f64 }
@packed struct Arr   { var x: u8; var i: [Inner; 2] }
@packed struct ArrOf { var x: u8; var i: [Inner; 1] }
@packed struct InP   { var x: u8; var i: Prim }
@packed struct Cst   { var x: u8; var i: CPt }
@packed struct Flat  { var x: u8; var i: Pair<u8> }
@packed struct TupB  { var x: u8; var t: (u8, u8) }
@packed struct BitB  { var x: u8; var h: LowBits }
@packed struct BitP  { var x: u8; var h: PackBits }
struct Plain { var x: u8; var i: Inner }

fn main() -> i32 {
    // LINUX-DAG: packed_field_not_packed.k:[[@LINE+1]]:40: warning [SC518W]: field 'i' is not packed on this target: 'Loc' is 12 bytes; packed, it would be 9
    @packed struct Loc { var x: u8;    var i: Inner }
    var a = Box<Inner> { x: 1 }
    var b = Box<Inner> { x: 2 }
    var c = Box<u32> { x: 1 }
    var d = Box<Pair<u64>> { x: 1 }
    var e = Nest<u32> { x: 1 }
    var f: Rec
    var g: Rec
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo -I %S/../../codegen/inputs %s --type-check-only --target=x86_64-linux-gnu 2>&1 | %FileCheck %s --check-prefix=LINUX --implicit-check-not='SC518W'
// RUN: %kairo -I %S/../../codegen/inputs %s --type-check-only --target=x86_64-linux-gnu -A SC518 2>&1 | %FileCheck %s --check-prefix=OFF --allow-empty
// RUN: %if sysroot-arm64-macosx %{ %kairo -I %S/../../codegen/inputs %s --type-check-only --target=arm64-apple-macosx 2>&1 | %FileCheck %s --check-prefix=OFF --allow-empty %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo -I %S/../../codegen/inputs %s --type-check-only --target=x86_64-windows-msvc 2>&1 | %FileCheck %s --check-prefix=OFF --allow-empty %}
// OFF-NOT: SC518
