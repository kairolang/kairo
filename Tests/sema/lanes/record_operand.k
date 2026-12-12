// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A record beside a lane vector is no scalar: the record's own operator is
// tried as for any operand, and with none the error is the ordinary missing
// operator, never the broadcast error with its splat fix-it. A pointer beside
// a lane vector keeps the broadcast error.

struct W {
    var x: f32

    fn op + (self, o: __builtin_f32x4) -> f32 {
        return self.x + o[0]
    }
}

struct Plain {
    var x: f32
}

fn accepted(a: __builtin_f32x4, w: W) -> f32 {
    var s: f32 = w + a
    return s
}

fn refused(a: __builtin_f32x4, w: W, p: Plain, q: *f32) {
    // CHECK: record_operand.k:[[@LINE+1]]:14: error [SC066E]: no operator '+' for operands '__builtin_f32x4' and 'W'
    var e1 = a + w
    // CHECK: record_operand.k:[[@LINE+1]]:14: error [SC066E]: no operator '*' for operands 'Plain' and '__builtin_f32x4'
    var e2 = p * a
    // CHECK: record_operand.k:[[@LINE+1]]:16: error [SC066E]: '+' mixes '__builtin_f32x4' and '*f32': a scalar is not broadcast
    var e3 = a + q
}
