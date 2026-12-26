// A bound and a `requires` clause give the answer `eval if T impl I` gives
// (if_impl_forms_run.k): only a member that fits and is `pub`, or
// one whose own file declares the `impl`, implements `Shape`, in one file and
// across two.

import self::inputs::if_impl_forms_lib::*
import self::inputs::if_impl_module::shapes::*

pub class NearFits {
    pub fn area(const self) -> i32 {
        return 7
    }

    pub fn NearFits(self) { }
}

pub class NearMut {
    pub fn area(self) -> i32 {
        return 7
    }

    pub fn NearMut(self) { }
}

pub class NearPriv {
    priv fn area(const self) -> i32 {
        return 7
    }

    pub fn NearPriv(self) { }
}

pub class NearPlain {
    fn area(const self) -> i32 {
        return 7
    }

    pub fn NearPlain(self) { }
}

pub class NearWide {
    pub fn area(const self) -> i64 {
        return 7
    }

    pub fn NearWide(self) { }
}

pub class NearMore {
    pub fn area(const self, n: i32) -> i32 {
        return 7
    }

    pub fn NearMore(self) { }
}

pub class NearFixed {
    pub static fn area() -> i32 {
        return 7
    }

    pub fn NearFixed(self) { }
}

pub class NearNone {
    pub fn NearNone(self) { }
}

pub class NearOwn impl Shape {
    priv fn area(const self) -> i32 {
        return 7
    }

    pub fn NearOwn(self) { }
}

pub class NearOwnPlain impl Shape {
    fn area(const self) -> i32 {
        return 7
    }

    pub fn NearOwnPlain(self) { }
}

fn <T impl Shape> bound(const x: T) { }
fn <T> clause(const x: T) requires T impl Shape { }

fn main() -> i32 {
    bound(NearFits())
    clause(NearFits())
    bound(NearMut())
    clause(NearMut())
    bound(NearPriv())
    clause(NearPriv())
    bound(NearPlain())
    clause(NearPlain())
    bound(NearWide())
    clause(NearWide())
    bound(NearMore())
    clause(NearMore())
    bound(NearFixed())
    clause(NearFixed())
    bound(NearNone())
    clause(NearNone())
    bound(NearOwn())
    clause(NearOwn())
    bound(NearOwnPlain())
    clause(NearOwnPlain())
    bound(FarFits())
    clause(FarFits())
    bound(FarMut())
    clause(FarMut())
    bound(FarPriv())
    clause(FarPriv())
    bound(FarPlain())
    clause(FarPlain())
    bound(FarWide())
    clause(FarWide())
    bound(FarMore())
    clause(FarMore())
    bound(FarFixed())
    clause(FarFixed())
    bound(FarNone())
    clause(FarNone())
    bound(FarOwn())
    clause(FarOwn())
    bound(FarOwnPlain())
    clause(FarOwnPlain())
    bound(ModProt())
    clause(ModPlain())
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: if_impl_forms_reject.k:91:5: error [SC162E]: 'NearMut' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:92:5: error [SC162E]: 'NearMut' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:93:5: error [SC162E]: 'NearPriv' does not conform to 'Shape': its 'area' is not public, and its file declares no 'impl Shape'
// CHECK: if_impl_forms_reject.k:94:5: error [SC162E]: 'NearPriv' does not conform to 'Shape': its 'area' is not public, and its file declares no 'impl Shape'
// CHECK: if_impl_forms_reject.k:95:5: error [SC162E]: 'NearPlain' does not conform to 'Shape': its 'area' is not public, and its file declares no 'impl Shape'
// CHECK: if_impl_forms_reject.k:96:5: error [SC162E]: 'NearPlain' does not conform to 'Shape': its 'area' is not public, and its file declares no 'impl Shape'
// CHECK: if_impl_forms_reject.k:97:5: error [SC162E]: 'NearWide' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:98:5: error [SC162E]: 'NearWide' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:99:5: error [SC162E]: 'NearMore' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:100:5: error [SC162E]: 'NearMore' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:101:5: error [SC162E]: 'NearFixed' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:102:5: error [SC162E]: 'NearFixed' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:103:5: error [SC162E]: 'NearNone' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:104:5: error [SC162E]: 'NearNone' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:111:5: error [SC162E]: 'FarMut' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:112:5: error [SC162E]: 'FarMut' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:113:5: error [SC162E]: 'FarPriv' does not conform to 'Shape': its 'area' is not public, and its file declares no 'impl Shape'
// CHECK: if_impl_forms_reject.k:114:5: error [SC162E]: 'FarPriv' does not conform to 'Shape': its 'area' is not public, and its file declares no 'impl Shape'
// CHECK: if_impl_forms_reject.k:115:5: error [SC162E]: 'FarPlain' does not conform to 'Shape': its 'area' is not public, and its file declares no 'impl Shape'
// CHECK: if_impl_forms_reject.k:116:5: error [SC162E]: 'FarPlain' does not conform to 'Shape': its 'area' is not public, and its file declares no 'impl Shape'
// CHECK: if_impl_forms_reject.k:117:5: error [SC162E]: 'FarWide' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:118:5: error [SC162E]: 'FarWide' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:119:5: error [SC162E]: 'FarMore' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:120:5: error [SC162E]: 'FarMore' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:121:5: error [SC162E]: 'FarFixed' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:122:5: error [SC162E]: 'FarFixed' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:123:5: error [SC162E]: 'FarNone' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:124:5: error [SC162E]: 'FarNone' does not conform to 'Shape': no member 'area' with the requirement's signature
// CHECK: if_impl_forms_reject.k:129:5: error [SC162E]: 'ModProt' does not conform to 'Shape': its 'area' is not public, and its file declares no 'impl Shape'
// CHECK: if_impl_forms_reject.k:130:5: error [SC162E]: 'ModPlain' does not conform to 'Shape': its 'area' is not public, and its file declares no 'impl Shape'
