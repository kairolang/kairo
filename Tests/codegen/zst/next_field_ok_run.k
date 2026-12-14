// Records with an over-aligned zero-sized field that SC442E accepts: one
// the compiler reorders, one with the zero-sized field first or last, one
// whose next field is as aligned, and generic instances of each shape. Each
// field's address is the record's plus its offsetof.

class Keep {
    var v: u8 = 0
    fn op finally(self) { }
}

class Keep8 {
    var v: u64 = 0
    fn op finally(self) { }
}

struct RO { var x: u8; var pad: [u64; 0]; var y: u8 }
struct Last { var x: u8; var y: Keep; var pad: [u64; 0] }
struct First { var pad: [u64; 0]; var x: u8; var y: Keep }
struct Wide { var x: u8; var pad: [u64; 0]; var y: Keep8 }
struct Pinned { var x: u8; var pad: [u64; 0]; @align(8) var y: Keep }
struct <T> GL { var x: u8; var y: u8; var z: [T; 0] }
struct <T> GF { var z: [T; 0]; var x: u8; var y: u8 }
struct <T> GW { var x: u8; var z: [T; 0]; var y: u64 }

fn <R> off(const r: R, f: usize) -> usize = f - (&r as usize)

fn main() -> i32 {
    var ro = RO { x: 1, y: 2 }
    if off(ro, &ro.y as usize) != (offsetof RO.y) || off(ro, &ro.pad as usize) != (offsetof RO.pad) {
        return 1
    }

    var l = Last { x: 1 }
    if off(l, &l.y as usize) != (offsetof Last.y) || off(l, &l.pad as usize) != (offsetof Last.pad) {
        return 2
    }

    var f = First { x: 1 }
    if off(f, &f.x as usize) != (offsetof First.x) || off(f, &f.y as usize) != (offsetof First.y) {
        return 3
    }

    var w = Wide { x: 1 }
    if off(w, &w.y as usize) != (offsetof Wide.y) || (offsetof Wide.y) != 8 {
        return 4
    }

    var p = Pinned { x: 1 }
    if off(p, &p.y as usize) != (offsetof Pinned.y) || (offsetof Pinned.y) != 8 {
        return 5
    }

    var gl = GL<u64> { x: 1, y: 2 }
    if off(gl, &gl.y as usize) != (offsetof GL<u64>.y) || off(gl, &gl.z as usize) != (offsetof GL<u64>.z) {
        return 6
    }

    var gf = GF<u64> { x: 1, y: 2 }
    if off(gf, &gf.y as usize) != (offsetof GF<u64>.y) || off(gf, &gf.z as usize) != (offsetof GF<u64>.z) {
        return 7
    }

    var gw = GW<u64> { x: 1, y: 2 }
    if off(gw, &gw.y as usize) != (offsetof GW<u64>.y) || off(gw, &gw.z as usize) != (offsetof GW<u64>.z) {
        return 8
    }

    return 0
}

// --- lit wiring ---
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --allow-empty --implicit-check-not=error
// RUN: %t.exe
