// What `@pack(N)` above 1 cannot cap: a base aligned above N, a virtual base,
// a base whose alignment is not known here, and the vtable pointer of a class
// with more than one base; nor does it take the bit-fields of these shapes.
// Every other generic, derived or virtual record takes it (codegen/layout_pack_shapes.k).

class Wide { pub var x: u64 = 0 }
class Small { pub var x: u16 = 0 }
class Other { pub var z: u8 = 0 }
class Poly { pub virtual fn f(self) { } }
class <T> Gen { pub var v: T? = null }

@pack(2) class A derives Wide { pub var a: u64 = 0 }
@pack(4) class B derives Poly { pub var a: u64 = 0 }
@pack(8) class C derives virtual Small { pub var a: u64 = 0 }
@pack(2) class D derives Gen<u8> { pub var a: u64 = 0 }
@pack(2) class E derives Small, Other { pub var a: u64 = 0; pub virtual fn f(self) { } }
@pack(2) class F { @fieldwidth(3) pub var a: u16 = 0; pub virtual fn f(self) { } }
@pack(2) class H derives A2 { pub var a: u64 = 0 }
class A2 derives Wide { pub var b: u8 = 0 }
@pack(4) struct <T> I { var v: *T?; @fieldwidth(3) var a: u32 }

@pack(8) class OkPoly derives Poly { pub var a: u64 = 0 }
@pack(2) class OkTwo derives Small, Other { pub var a: u64 = 0 }
@pack(2) class OkChain derives OkTwo { pub var b: u64 = 0 }
@pack(2) class OkVirt derives Small { pub var a: u64 = 0; pub virtual fn f(self) { } }
@pack(2) class <T> OkGen derives Small { pub var v: T? = null; pub virtual fn f(self) { } }
@pack(4) class OkOwn { pub var a: u64 = 0; pub virtual fn f(self) { } }
@pack(4) struct OkBits { @fieldwidth(3) var a: u32 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --target x86_64-linux-musl 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: layout_pack_shapes_misuse.k:12:1: error [SC477E]: '@pack(2)' cannot cap the base 'Wide', which is aligned to 8: a base keeps its own alignment
// CHECK: layout_pack_shapes_misuse.k:13:1: error [SC477E]: '@pack(4)' cannot cap the base 'Poly', which is aligned to 8: a base keeps its own alignment
// CHECK: layout_pack_shapes_misuse.k:14:1: error [SC477E]: '@pack(8)' cannot cap the virtual base 'Small', which the Microsoft ABI places by its own alignment
// CHECK: layout_pack_shapes_misuse.k:15:1: error [SC477E]: '@pack(2)' cannot cap the base 'Gen<u8>': its alignment is not known where the record is declared
// CHECK: layout_pack_shapes_misuse.k:16:1: error [SC477E]: '@pack(2)' cannot cap the vtable pointer, which is aligned to 8, of a class with more than one base
// CHECK: layout_pack_shapes_misuse.k:17:1: error [SC477E]: '@pack(2)' cannot cap the '@fieldwidth' fields of a generic record or a class with a base or a virtual method: '#pragma pack' lets a bit-field cross its storage unit, and no attribute does
// CHECK: layout_pack_shapes_misuse.k:18:1: error [SC477E]: '@pack(2)' cannot cap the base 'A2', which is aligned to 8: a base keeps its own alignment
// CHECK: layout_pack_shapes_misuse.k:20:1: error [SC477E]: '@pack(4)' cannot cap the '@fieldwidth' fields of a generic record or a class
