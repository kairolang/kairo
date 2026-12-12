// `offsetof S.f` is the byte offset of field `f` in the layout the program
// has: a usize a declaration-scope `eval if`, an `eval` constant and a
// function body all read alike, and the offset C gives the same record
// declared in a header. A field of a field adds the two offsets; a field
// of a generic instance is read at that instance. A record whose fields
// are stored reordered answers for where they are stored, in the fold and
// at run time.

ffi "c" import "offsetof_c.h"

@layout(c) struct Wire { var kind: u8; var len: u64; var crc: u16 }
@layout(c) struct Outer { var tag: u8; var w: Wire }
struct Free { var kind: u8; var len: u64; var crc: u16 }
struct <T> Pair { var x: u8; var y: T }

eval if (offsetof Wire.len == 8) && (offsetof Wire.crc == 16) && (offsetof Outer.w.crc == 24) && (offsetof Free.len == 0) && (offsetof Free.crc == 8) && (offsetof Free.kind == 10) {
    fn folded_ok() -> bool { return true }
} else {
    fn folded_ok() -> bool { return false }
}

eval WIRE_CRC: usize = offsetof Wire.crc
eval FREE_KIND: usize = offsetof(Free.kind)

fn main() -> i32 {
    if !folded_ok() { return 1 }
    if (offsetof Wire.kind) as i32 != c_wire_kind() { return 2 }
    if (offsetof Wire.len) as i32 != c_wire_len() { return 3 }
    if WIRE_CRC as i32 != c_wire_crc() { return 4 }
    if (offsetof Outer.w.crc) as i32 != c_outer_w_crc() { return 5 }
    if offsetof(Pair<u64>.y) != 8 || offsetof(Pair<u16>.y) != 2 { return 6 }
    eval if offsetof Free.kind != 10 {
        return 7
    }

    var f    = Free { kind: 1, len: 2, crc: 3 }
    var base = unsafe ((unsafe &f) as usize)
    var at   = unsafe ((unsafe &f.kind) as usize)
    if at - base != FREE_KIND { return 8 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe
