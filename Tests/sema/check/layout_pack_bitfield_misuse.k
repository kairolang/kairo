// Misuses of `@pack(N)` and `@bitfield(N)`, and the layout attributes that
// cannot stand together on one declaration. Taking a bit-field's address is
// layout_bitfield_address.k.

@pack(4) fn f() { }

struct OnField { @pack(2) var a: u8 }

@pack(3) struct BadN { var a: u8 }

@bitfield(3) struct OnRecord { var a: u8 }

struct Bits {
    @bitfield(0) var zero: u8
    @bitfield(9) var wide: u8
    @bitfield(2) var flag: bool
    @bitfield(3) var fl: f32
    @bitfield(3) var s: string
    @bitfield(3) var r: BadN
    @bitfield(4) @align(4) var g: u32
    @bitfield(4) var ok: u32
}

@packed @align(4) struct PackedAlign { var a: u8 }

@packed @pack(2) struct PackedPack { var a: u8 }

@pack(1) @align(8) struct OneAlign { var a: u8 }

@pack(2) struct <T> Gen { var v: T }

@pack(2) struct CappedBits { @bitfield(3) var a: u32 }

class Base { pub var x: u64 }
@pack(2) class Derived derives Base { pub var a: u64 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: layout_pack_bitfield_misuse.k:5:1: error [SC143E]: '@pack' applies only to a class, struct or union
// CHECK: layout_pack_bitfield_misuse.k:7:18: error [SC143E]: '@pack' applies only to a class, struct or union
// CHECK: layout_pack_bitfield_misuse.k:9:7: error [SC144E]: '@pack' expects one integer literal that is a power of two, at most 268435456: '@pack(4)'
// CHECK: layout_pack_bitfield_misuse.k:11:1: error [SC143E]: '@bitfield' applies only to a field of a class, struct or union that is neither 'static' nor 'const'
// CHECK: layout_pack_bitfield_misuse.k:14:15: error [SC144E]: '@bitfield' expects one integer literal from 1 to 8, the width of 'u8' in bits
// CHECK: layout_pack_bitfield_misuse.k:15:15: error [SC144E]: '@bitfield' expects one integer literal from 1 to 8, the width of 'u8' in bits
// CHECK: layout_pack_bitfield_misuse.k:16:15: error [SC144E]: '@bitfield' expects one integer literal from 1 to 1, the width of 'bool' in bits
// CHECK: layout_pack_bitfield_misuse.k:17:5: error [SC474E]: '@bitfield' needs a field of integer, 'bool' or plain enum type, not 'f32'
// CHECK: layout_pack_bitfield_misuse.k:18:5: error [SC474E]: '@bitfield' needs a field of integer, 'bool' or plain enum type, not 'string'
// CHECK: layout_pack_bitfield_misuse.k:19:5: error [SC474E]: '@bitfield' needs a field of integer, 'bool' or plain enum type, not 'BadN'
// CHECK: layout_pack_bitfield_misuse.k:20:18: error [SC476E]: '@align' cannot be combined with '@bitfield' on one field
// CHECK: layout_pack_bitfield_misuse.k:26:9: error [SC476E]: '@pack' cannot be combined with '@packed' on one record
// CHECK: layout_pack_bitfield_misuse.k:30:1: error [SC477E]: '@pack(2)' cannot cap the members of a generic record; only '@pack(1)', which is '@packed', can
// CHECK: layout_pack_bitfield_misuse.k:32:30: error [SC477E]: '@bitfield' is not supported on a field of an '@pack(2)' record: 'u32' is aligned to 4, above 2; use a type aligned to 2 or less, or '@packed'
// CHECK: layout_pack_bitfield_misuse.k:35:1: error [SC477E]: '@pack(2)' cannot cap the members of a class with a base; only '@pack(1)', which is '@packed', can
