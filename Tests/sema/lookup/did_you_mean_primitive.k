// A static member a primitive does not have gets the "did you mean" note a
// class's member gets, at the member's name: for a misspelling, and for the
// one member the typed name begins.

extend i32 {
    static fn zorbify(n: i32) -> i32 { return n }
    static fn quantize_all(n: i32) -> i32 { return n }
}

fn slip() -> i32 {
    return i32::zorbfiy(1)
}

fn beginning() -> i32 {
    return i32::quantize(1)
}

fn nothing_near() -> i32 {
    return i32::wwwwww(1)
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not=R078N
// CHECK:      did_you_mean_primitive.k:11:12: error [R024E]: 'i32' is a primitive type; it has no member 'zorbfiy'
// CHECK-NEXT: fix-it:"{{.*}}did_you_mean_primitive.k":{11:17-11:24}:"zorbify"
// CHECK-NEXT: did_you_mean_primitive.k:11:17: note [R078N]: did you mean 'zorbify'?
// CHECK-NEXT: did_you_mean_primitive.k:6:15: note [R078N]: 'zorbify' is declared here
// CHECK-NEXT: did_you_mean_primitive.k:15:12: error [R024E]: 'i32' is a primitive type; it has no member 'quantize'
// CHECK-NEXT: fix-it:"{{.*}}did_you_mean_primitive.k":{15:17-15:25}:"quantize_all"
// CHECK-NEXT: did_you_mean_primitive.k:15:17: note [R078N]: did you mean 'quantize_all'?
// CHECK-NEXT: did_you_mean_primitive.k:7:15: note [R078N]: 'quantize_all' is declared here
// CHECK-NEXT: did_you_mean_primitive.k:19:12: error [R024E]: 'i32' is a primitive type; it has no member 'wwwwww'
