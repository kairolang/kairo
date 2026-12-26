// Every shape of record an `ffi "c"` function takes or returns by value travels
// as C passes the struct of the same fields: in the IR, each function here has
// the signature clang gives its C declaration in inputs/shapes.c. a_X takes X,
// r_X returns it, and d_X, defined here, does both.

@layout(c)
struct F8 {
    var m0: f32
    var m1: f32
}

@layout(c)
struct F12 {
    var m0: f32
    var m1: f32
    var m2: f32
}

@layout(c)
struct F16 {
    var m0: f64
    var m1: f64
}

@layout(c)
struct F16x4 {
    var m0: f32
    var m1: f32
    var m2: f32
    var m3: f32
}

@layout(c)
struct F24 {
    var m0: f64
    var m1: f64
    var m2: f64
}

@layout(c)
struct F32 {
    var m0: f64
    var m1: f64
    var m2: f64
    var m3: f64
}

@layout(c)
struct F20 {
    var m0: f32
    var m1: f32
    var m2: f32
    var m3: f32
    var m4: f32
}

@layout(c)
struct I8 {
    var m0: i32
    var m1: i32
}

@layout(c)
struct I12 {
    var m0: i32
    var m1: i32
    var m2: i32
}

@layout(c)
struct I16 {
    var m0: i32
    var m1: i32
    var m2: i32
    var m3: i32
}

@layout(c)
struct I24 {
    var m0: i64
    var m1: i64
    var m2: i64
}

@layout(c)
struct M8 {
    var m0: i32
    var m1: f32
}

@layout(c)
struct M12 {
    var m0: f32
    var m1: i32
    var m2: f32
}

@layout(c)
struct M16 {
    var m0: i64
    var m1: f64
}

@layout(c)
struct M24 {
    var m0: f64
    var m1: i64
    var m2: f64
}

@layout(c)
struct N12 {
    var m0: F8
    var m1: f32
}

@layout(c)
struct N16 {
    var m0: F8
    var m1: F8
}

@layout(c)
struct N24 {
    var m0: F16
    var m1: f64
}

@layout(c)
struct NI12 {
    var m0: I8
    var m1: i32
}

@layout(c)
struct AF8 {
    var m0: [f32; 2]
}

@layout(c)
struct AF12 {
    var m0: [f32; 3]
}

@layout(c)
struct AF16 {
    var m0: [f64; 2]
}

@layout(c)
struct AF24 {
    var m0: [f64; 3]
}

@layout(c)
struct AI16 {
    var m0: [i32; 4]
}

@layout(c)
struct K1 {
    var m0: i8 = 0
    fn K1(self) { }
}

@layout(c)
struct K3 {
    var m0: i8 = 0
    var m1: i8 = 0
    var m2: i8 = 0
    fn K3(self) { }
}

@layout(c)
struct K4 {
    var m0: i32 = 0
    fn K4(self) { }
}

@layout(c)
struct K8 {
    var m0: i32 = 0
    var m1: i32 = 0
    fn K8(self) { }
}

@layout(c)
struct K12 {
    var m0: i32 = 0
    var m1: i32 = 0
    var m2: i32 = 0
    fn K12(self) { }
}

@layout(c)
struct K16 {
    var m0: i64 = 0
    var m1: i64 = 0
    fn K16(self) { }
}

@layout(c)
struct K32 {
    var m0: i64 = 0
    var m1: i64 = 0
    var m2: i64 = 0
    var m3: i64 = 0
    fn K32(self) { }
}

@layout(c)
struct KF8 {
    var m0: f32 = 0.0
    var m1: f32 = 0.0
    fn KF8(self) { }
}

@layout(c)
struct KN {
    var m0: K8
}

@layout(c)
struct CT {
    var m0: i32 = 0
    fn CT(self) = default
}

union UF {
    var a: f32
    var b: f32
}

@layout(c)
struct HU {
    var u: UF
    var c: f32
}

class CL {
    pub var a: f32 = 0.0
    pub var b: f32 = 0.0
}

class PRV {
    var a: i32 = 0
}

class PUB {
    pub var a: i32 = 0
    pub fn get(self) -> i32 {
        return self.a
    }
}

class DRV derives PUB { }

class FDR derives CL {
    pub var c: f32 = 0.0
}

class PRO {
    prot var a: i32 = 0
}

struct PRS {
    priv var a: i32
    priv var b: i32
}

struct HU1 {
    var u: UF
}

struct DEL {
    var a: i32
    var b: i32

    fn DEL(self) = delete
}

@layout(c)
struct CF {
    const a: f32
    const b: f32
}

@layout(c)
struct CS {
    const a: i32
}

@layout(c)
struct WC {
    var k: CS = CS { a: 1 }
}

struct <T> G {
    var a: T
    var b: T
}

@layout(c)
struct VS {
    var a: __builtin_f32x4
    var b: __builtin_f32x4
}

@layout(c)
struct VCT {
    var a: __builtin_f32x4
    fn VCT(self) { }
}

@align(16)
struct AL {
    var a: f32
    var b: f32
}

@layout(c)
struct BO {
    var a: bool
    var b: bool
}

@layout(c)
struct MX {
    var a: f32
    var b: bool
}

@layout(c)
struct PT {
    var p: *i32
}

@layout(c)
struct FN {
    var f: unsafe fn(i32) -> i32
}

enum Pay {
    X { v: f32 },
    Y { v: i32 },
}

ffi "c" fn r_F8() -> F8
ffi "c" fn a_F8(v: F8)
ffi "c" fn d_F8(v: F8) -> F8 {
    return v
}

ffi "c" fn r_F12() -> F12
ffi "c" fn a_F12(v: F12)
ffi "c" fn d_F12(v: F12) -> F12 {
    return v
}

ffi "c" fn r_F16() -> F16
ffi "c" fn a_F16(v: F16)
ffi "c" fn d_F16(v: F16) -> F16 {
    return v
}

ffi "c" fn r_F16x4() -> F16x4
ffi "c" fn a_F16x4(v: F16x4)
ffi "c" fn d_F16x4(v: F16x4) -> F16x4 {
    return v
}

ffi "c" fn r_F24() -> F24
ffi "c" fn a_F24(v: F24)
ffi "c" fn d_F24(v: F24) -> F24 {
    return v
}

ffi "c" fn r_F32() -> F32
ffi "c" fn a_F32(v: F32)
ffi "c" fn d_F32(v: F32) -> F32 {
    return v
}

ffi "c" fn r_F20() -> F20
ffi "c" fn a_F20(v: F20)
ffi "c" fn d_F20(v: F20) -> F20 {
    return v
}

ffi "c" fn r_I8() -> I8
ffi "c" fn a_I8(v: I8)
ffi "c" fn d_I8(v: I8) -> I8 {
    return v
}

ffi "c" fn r_I12() -> I12
ffi "c" fn a_I12(v: I12)
ffi "c" fn d_I12(v: I12) -> I12 {
    return v
}

ffi "c" fn r_I16() -> I16
ffi "c" fn a_I16(v: I16)
ffi "c" fn d_I16(v: I16) -> I16 {
    return v
}

ffi "c" fn r_I24() -> I24
ffi "c" fn a_I24(v: I24)
ffi "c" fn d_I24(v: I24) -> I24 {
    return v
}

ffi "c" fn r_M8() -> M8
ffi "c" fn a_M8(v: M8)
ffi "c" fn d_M8(v: M8) -> M8 {
    return v
}

ffi "c" fn r_M12() -> M12
ffi "c" fn a_M12(v: M12)
ffi "c" fn d_M12(v: M12) -> M12 {
    return v
}

ffi "c" fn r_M16() -> M16
ffi "c" fn a_M16(v: M16)
ffi "c" fn d_M16(v: M16) -> M16 {
    return v
}

ffi "c" fn r_M24() -> M24
ffi "c" fn a_M24(v: M24)
ffi "c" fn d_M24(v: M24) -> M24 {
    return v
}

ffi "c" fn r_N12() -> N12
ffi "c" fn a_N12(v: N12)
ffi "c" fn d_N12(v: N12) -> N12 {
    return v
}

ffi "c" fn r_N16() -> N16
ffi "c" fn a_N16(v: N16)
ffi "c" fn d_N16(v: N16) -> N16 {
    return v
}

ffi "c" fn r_N24() -> N24
ffi "c" fn a_N24(v: N24)
ffi "c" fn d_N24(v: N24) -> N24 {
    return v
}

ffi "c" fn r_NI12() -> NI12
ffi "c" fn a_NI12(v: NI12)
ffi "c" fn d_NI12(v: NI12) -> NI12 {
    return v
}

ffi "c" fn r_AF8() -> AF8
ffi "c" fn a_AF8(v: AF8)
ffi "c" fn d_AF8(v: AF8) -> AF8 {
    return v
}

ffi "c" fn r_AF12() -> AF12
ffi "c" fn a_AF12(v: AF12)
ffi "c" fn d_AF12(v: AF12) -> AF12 {
    return v
}

ffi "c" fn r_AF16() -> AF16
ffi "c" fn a_AF16(v: AF16)
ffi "c" fn d_AF16(v: AF16) -> AF16 {
    return v
}

ffi "c" fn r_AF24() -> AF24
ffi "c" fn a_AF24(v: AF24)
ffi "c" fn d_AF24(v: AF24) -> AF24 {
    return v
}

ffi "c" fn r_AI16() -> AI16
ffi "c" fn a_AI16(v: AI16)
ffi "c" fn d_AI16(v: AI16) -> AI16 {
    return v
}

ffi "c" fn r_K1() -> K1
ffi "c" fn a_K1(v: K1)
ffi "c" fn d_K1(v: K1) -> K1 {
    return v
}

ffi "c" fn r_K3() -> K3
ffi "c" fn a_K3(v: K3)
ffi "c" fn d_K3(v: K3) -> K3 {
    return v
}

ffi "c" fn r_K4() -> K4
ffi "c" fn a_K4(v: K4)
ffi "c" fn d_K4(v: K4) -> K4 {
    return v
}

ffi "c" fn r_K8() -> K8
ffi "c" fn a_K8(v: K8)
ffi "c" fn d_K8(v: K8) -> K8 {
    return v
}

ffi "c" fn r_K12() -> K12
ffi "c" fn a_K12(v: K12)
ffi "c" fn d_K12(v: K12) -> K12 {
    return v
}

ffi "c" fn r_K16() -> K16
ffi "c" fn a_K16(v: K16)
ffi "c" fn d_K16(v: K16) -> K16 {
    return v
}

ffi "c" fn r_K32() -> K32
ffi "c" fn a_K32(v: K32)
ffi "c" fn d_K32(v: K32) -> K32 {
    return v
}

ffi "c" fn r_KF8() -> KF8
ffi "c" fn a_KF8(v: KF8)
ffi "c" fn d_KF8(v: KF8) -> KF8 {
    return v
}

ffi "c" fn r_KN() -> KN
ffi "c" fn a_KN(v: KN)
ffi "c" fn d_KN(v: KN) -> KN {
    return v
}

ffi "c" fn r_CT() -> CT
ffi "c" fn a_CT(v: CT)
ffi "c" fn d_CT(v: CT) -> CT {
    return v
}

ffi "c" fn r_UF() -> UF
ffi "c" fn a_UF(v: UF)
ffi "c" fn d_UF(v: UF) -> UF {
    return v
}

ffi "c" fn r_HU() -> HU
ffi "c" fn a_HU(v: HU)
ffi "c" fn d_HU(v: HU) -> HU {
    return v
}

ffi "c" fn r_CL() -> CL
ffi "c" fn a_CL(v: CL)
ffi "c" fn d_CL(v: CL) -> CL {
    return v
}

ffi "c" fn r_PRV() -> PRV
ffi "c" fn a_PRV(v: PRV)
ffi "c" fn d_PRV(v: PRV) -> PRV {
    return v
}

ffi "c" fn r_PUB() -> PUB
ffi "c" fn a_PUB(v: PUB)
ffi "c" fn d_PUB(v: PUB) -> PUB {
    return v
}

ffi "c" fn r_DRV() -> DRV
ffi "c" fn a_DRV(v: DRV)
ffi "c" fn d_DRV(v: DRV) -> DRV {
    return v
}

ffi "c" fn r_CF() -> CF
ffi "c" fn a_CF(v: CF)
ffi "c" fn d_CF(v: CF) -> CF {
    return v
}

ffi "c" fn r_CS() -> CS
ffi "c" fn a_CS(v: CS)
ffi "c" fn d_CS(v: CS) -> CS {
    return v
}

ffi "c" fn r_WC() -> WC
ffi "c" fn a_WC(v: WC)
ffi "c" fn d_WC(v: WC) -> WC {
    return v
}

ffi "c" fn r_GI() -> G<f32>
ffi "c" fn a_GI(v: G<f32>)
ffi "c" fn d_GI(v: G<f32>) -> G<f32> {
    return v
}

ffi "c" fn r_VS() -> VS
ffi "c" fn a_VS(v: VS)
ffi "c" fn d_VS(v: VS) -> VS {
    return v
}

ffi "c" fn r_VCT() -> VCT
ffi "c" fn a_VCT(v: VCT)
ffi "c" fn d_VCT(v: VCT) -> VCT {
    return v
}

ffi "c" fn r_AL() -> AL
ffi "c" fn a_AL(v: AL)
ffi "c" fn d_AL(v: AL) -> AL {
    return v
}

ffi "c" fn r_BO() -> BO
ffi "c" fn a_BO(v: BO)
ffi "c" fn d_BO(v: BO) -> BO {
    return v
}

ffi "c" fn r_MX() -> MX
ffi "c" fn a_MX(v: MX)
ffi "c" fn d_MX(v: MX) -> MX {
    return v
}

ffi "c" fn r_PT() -> PT
ffi "c" fn a_PT(v: PT)
ffi "c" fn d_PT(v: PT) -> PT {
    return v
}

ffi "c" fn r_FN() -> FN
ffi "c" fn a_FN(v: FN)
ffi "c" fn d_FN(v: FN) -> FN {
    return v
}

ffi "c" fn r_Pay() -> Pay
ffi "c" fn a_Pay(v: Pay)
ffi "c" fn d_Pay(v: Pay) -> Pay {
    return v
}

ffi "c" fn r_TF() -> (f32, f32)
ffi "c" fn a_TF(v: (f32, f32))
ffi "c" fn d_TF(v: (f32, f32)) -> (f32, f32) {
    return v
}

ffi "c" fn r_TI() -> (i32, i32)
ffi "c" fn a_TI(v: (i32, i32))
ffi "c" fn d_TI(v: (i32, i32)) -> (i32, i32) {
    return v
}

ffi "c" fn r_NB() -> bool?
ffi "c" fn a_NB(v: bool?)
ffi "c" fn d_NB(v: bool?) -> bool? {
    return v
}

ffi "c" fn r_NI() -> i32?
ffi "c" fn a_NI(v: i32?)
ffi "c" fn d_NI(v: i32?) -> i32? {
    return v
}

ffi "c" fn r_NF() -> F8?
ffi "c" fn a_NF(v: F8?)
ffi "c" fn d_NF(v: F8?) -> F8? {
    return v
}

ffi "c" fn r_NP() -> *i32?
ffi "c" fn a_NP(v: *i32?)
ffi "c" fn d_NP(v: *i32?) -> *i32? {
    return v
}

ffi "c" fn r_NU() -> unsafe *u8?
ffi "c" fn a_NU(v: unsafe *u8?)
ffi "c" fn d_NU(v: unsafe *u8?) -> unsafe *u8? {
    return v
}

ffi "c" fn r_SL() -> [i32;]
ffi "c" fn a_SL(v: [i32;])
ffi "c" fn d_SL(v: [i32;]) -> [i32;] {
    return v
}

ffi "c" fn r_FDR() -> FDR
ffi "c" fn a_FDR(v: FDR)
ffi "c" fn d_FDR(v: FDR) -> FDR {
    return v
}

ffi "c" fn r_PRO() -> PRO
ffi "c" fn a_PRO(v: PRO)
ffi "c" fn d_PRO(v: PRO) -> PRO {
    return v
}

ffi "c" fn r_PRS() -> PRS
ffi "c" fn a_PRS(v: PRS)
ffi "c" fn d_PRS(v: PRS) -> PRS {
    return v
}

ffi "c" fn r_HU1() -> HU1
ffi "c" fn a_HU1(v: HU1)
ffi "c" fn d_HU1(v: HU1) -> HU1 {
    return v
}

ffi "c" fn r_DEL() -> DEL
ffi "c" fn a_DEL(v: DEL)
ffi "c" fn d_DEL(v: DEL) -> DEL {
    return v
}

ffi "c" fn r_TB() -> (bool, bool)
ffi "c" fn a_TB(v: (bool, bool))
ffi "c" fn d_TB(v: (bool, bool)) -> (bool, bool) {
    return v
}

ffi "c" fn r_TU() -> (u8, u8)
ffi "c" fn a_TU(v: (u8, u8))
ffi "c" fn d_TU(v: (u8, u8)) -> (u8, u8) {
    return v
}

ffi "c" fn r_TF3() -> (f32, f32, f32)
ffi "c" fn a_TF3(v: (f32, f32, f32))
ffi "c" fn d_TF3(v: (f32, f32, f32)) -> (f32, f32, f32) {
    return v
}

ffi "c" fn r_TI3() -> (i32, i32, i32)
ffi "c" fn a_TI3(v: (i32, i32, i32))
ffi "c" fn d_TI3(v: (i32, i32, i32)) -> (i32, i32, i32) {
    return v
}

ffi "c" fn r_TP() -> (*i32, *i32)
ffi "c" fn a_TP(v: (*i32, *i32))
ffi "c" fn d_TP(v: (*i32, *i32)) -> (*i32, *i32) {
    return v
}

// A Kairo pack is one slice parameter, so its function has a fixed signature.
ffi "c" fn r_pack(...xs: i32) -> unsafe *u8?

// Kairo to Kairo over the C name.
pub fn use_all() {
    a_F8(d_F8(r_F8()))
    a_F12(d_F12(r_F12()))
    a_F16(d_F16(r_F16()))
    a_F16x4(d_F16x4(r_F16x4()))
    a_F24(d_F24(r_F24()))
    a_F32(d_F32(r_F32()))
    a_F20(d_F20(r_F20()))
    a_I8(d_I8(r_I8()))
    a_I12(d_I12(r_I12()))
    a_I16(d_I16(r_I16()))
    a_I24(d_I24(r_I24()))
    a_M8(d_M8(r_M8()))
    a_M12(d_M12(r_M12()))
    a_M16(d_M16(r_M16()))
    a_M24(d_M24(r_M24()))
    a_N12(d_N12(r_N12()))
    a_N16(d_N16(r_N16()))
    a_N24(d_N24(r_N24()))
    a_NI12(d_NI12(r_NI12()))
    a_AF8(d_AF8(r_AF8()))
    a_AF12(d_AF12(r_AF12()))
    a_AF16(d_AF16(r_AF16()))
    a_AF24(d_AF24(r_AF24()))
    a_AI16(d_AI16(r_AI16()))
    a_K1(d_K1(r_K1()))
    a_K3(d_K3(r_K3()))
    a_K4(d_K4(r_K4()))
    a_K8(d_K8(r_K8()))
    a_K12(d_K12(r_K12()))
    a_K16(d_K16(r_K16()))
    a_K32(d_K32(r_K32()))
    a_KF8(d_KF8(r_KF8()))
    a_KN(d_KN(r_KN()))
    a_CT(d_CT(r_CT()))
    a_UF(d_UF(r_UF()))
    a_HU(d_HU(r_HU()))
    a_CL(d_CL(r_CL()))
    a_PRV(d_PRV(r_PRV()))
    a_PUB(d_PUB(r_PUB()))
    a_DRV(d_DRV(r_DRV()))
    a_CF(d_CF(r_CF()))
    a_CS(d_CS(r_CS()))
    a_WC(d_WC(r_WC()))
    a_GI(d_GI(r_GI()))
    a_VS(d_VS(r_VS()))
    a_VCT(d_VCT(r_VCT()))
    a_AL(d_AL(r_AL()))
    a_BO(d_BO(r_BO()))
    a_MX(d_MX(r_MX()))
    a_PT(d_PT(r_PT()))
    a_FN(d_FN(r_FN()))
    a_Pay(d_Pay(r_Pay()))
    a_TF(d_TF(r_TF()))
    a_TI(d_TI(r_TI()))
    a_NB(d_NB(r_NB()))
    a_NI(d_NI(r_NI()))
    a_NF(d_NF(r_NF()))
    a_NP(d_NP(r_NP()))
    a_NU(d_NU(r_NU()))
    a_SL(d_SL(r_SL()))
    a_FDR(d_FDR(r_FDR()))
    a_PRO(d_PRO(r_PRO()))
    a_PRS(d_PRS(r_PRS()))
    a_HU1(d_HU1(r_HU1()))
    a_DEL(d_DEL(r_DEL()))
    a_TB(d_TB(r_TB()))
    a_TU(d_TU(r_TU()))
    a_TF3(d_TF3(r_TF3()))
    a_TI3(d_TI3(r_TI3()))
    a_TP(d_TP(r_TP()))
    r_pack(1, 2)
}

fn main() { }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-aarch64-windows-msvc || sysroot-x86_64-windows-msvc || sysroot-i686-windows-msvc || sysroot-x86_64-windows-gnu || sysroot-x86_64-linux-gnu
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: %if sysroot-aarch64-windows-msvc %{ %kairo %s --target=aarch64-windows-msvc --emit=llvm-ir -c -O1 -A C890W -A SC388W --emit-scope=inputs -o %t.d/k.ll %}
// RUN: %if sysroot-aarch64-windows-msvc %{ %bundled_clang --target=aarch64-windows-msvc -std=c17 -O1 -S -emit-llvm -o %t.d/c.ll %S/inputs/shapes.c %}
// RUN: %if sysroot-aarch64-windows-msvc %{ python3 -I %S/inputs/compare.py %t.d/k.ll %t.d/c.ll --expect 211 %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %kairo %s --target=x86_64-windows-msvc --emit=llvm-ir -c -O1 -A C890W -A SC388W --emit-scope=inputs -o %t.d/k.ll %}
// RUN: %if sysroot-x86_64-windows-msvc %{ %bundled_clang --target=x86_64-windows-msvc -std=c17 -O1 -S -emit-llvm -o %t.d/c.ll %S/inputs/shapes.c %}
// RUN: %if sysroot-x86_64-windows-msvc %{ python3 -I %S/inputs/compare.py %t.d/k.ll %t.d/c.ll --expect 211 %}
// RUN: %if sysroot-i686-windows-msvc %{ %kairo %s --target=i686-windows-msvc --emit=llvm-ir -c -O1 -A C890W -A SC388W --emit-scope=inputs -o %t.d/k.ll %}
// RUN: %if sysroot-i686-windows-msvc %{ %bundled_clang --target=i686-windows-msvc -std=c17 -O1 -S -emit-llvm -o %t.d/c.ll %S/inputs/shapes.c %}
// RUN: %if sysroot-i686-windows-msvc %{ python3 -I %S/inputs/compare.py %t.d/k.ll %t.d/c.ll --expect 211 %}
// RUN: %if sysroot-x86_64-windows-gnu %{ %kairo %s --target=x86_64-windows-gnu --emit=llvm-ir -c -O1 -A C890W -A SC388W --emit-scope=inputs -o %t.d/k.ll %}
// RUN: %if sysroot-x86_64-windows-gnu %{ %bundled_clang --target=x86_64-windows-gnu -std=c17 -O1 -S -emit-llvm -o %t.d/c.ll %S/inputs/shapes.c %}
// RUN: %if sysroot-x86_64-windows-gnu %{ python3 -I %S/inputs/compare.py %t.d/k.ll %t.d/c.ll --expect 211 %}
// RUN: %if sysroot-x86_64-linux-gnu %{ %kairo %s --target=x86_64-linux-gnu --emit=llvm-ir -c -O1 -A C890W -A SC388W --emit-scope=inputs -o %t.d/k.ll %}
// RUN: %if sysroot-x86_64-linux-gnu %{ %bundled_clang --target=x86_64-linux-gnu -std=c17 -O1 -S -emit-llvm -o %t.d/c.ll %S/inputs/shapes.c %}
// RUN: %if sysroot-x86_64-linux-gnu %{ python3 -I %S/inputs/compare.py %t.d/k.ll %t.d/c.ll --expect 211 %}
