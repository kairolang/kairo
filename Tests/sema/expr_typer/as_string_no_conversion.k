// `v as string` on a type with no such conversion is an error of the type
// check, for a concrete type and on a generic parameter. A type that meets
// `ByteRange` converts.

class Plain {
    var x: i32 = 0
}

// The bytes are `u8`, where `ByteRange` asks for `__builtin_c_char`.
class Bytes {
    var b: [u8; 2] = [65, 66]

    pub fn data(const self) -> unsafe *const u8 = unsafe &self.b[0]
    pub fn size(const self) -> usize = 2
}

class Text {
    var b: [__builtin_c_char; 2]

    pub fn data(const self) -> unsafe *const __builtin_c_char = unsafe &self.b[0]
    pub fn size(const self) -> usize = 2
}

// CHECK-DAG: [[@LINE+1]]:{{.*}}error [R051E]: 'as string' on 'T' needs a bound that declares 'op as' returning 'string'
fn <T> generic(const v: T) -> string = v as string

fn main() -> i32 {
    var plain = Plain()
    // CHECK-DAG: [[@LINE+1]]:{{.*}}error [SC027E]: no conversion from 'Plain' to 'string'
    var a = plain as string

    var bytes = Bytes()
    // CHECK-DAG: [[@LINE+1]]:{{.*}}error [SC027E]: no conversion from 'Bytes' to 'string'
    var b = bytes as string

    var array = [1, 2, 3]
    // CHECK-DAG: [[@LINE+1]]:{{.*}}error [SC027E]: no conversion from '[i32; 3]' to 'string'
    var c = array as string

    var chars: [__builtin_c_char; 2]
    // CHECK-DAG: [[@LINE+1]]:{{.*}}error [SC027E]: no conversion from '[c_char; 2]' to 'string'
    var d = chars as string

    var pair = (1, 2)
    // CHECK-DAG: [[@LINE+1]]:{{.*}}error [SC027E]: no conversion from '(i32, i32)' to 'string'
    var e = pair as string

    var text = Text()
    var f    = text as string
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
