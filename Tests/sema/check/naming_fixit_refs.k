// A held name's rename covers every token bound to it, and none when the new
// spelling already names something else: the tokens are found by spelling.

eval lo: i32 = 1
eval hi: i32 = 2
fn uses() -> i32 {
    return lo + lo * 2
}

fn clash() -> i32 {
    var HI = 3
    return HI + hi
}

fn par(Bad: i32) -> i32 {
    return Bad + 1
}

fn main() -> i32 {
    return uses() + clash()
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only -W SC388 %s 2>&1 || true; } | %FileCheck %s
// CHECK: naming_fixit_refs.k:4:6: warning [SC388W]: constant 'lo' is not UPPER_SNAKE_CASE; the convention is 'LO'
// CHECK-NEXT: fix-it:"{{.*}}naming_fixit_refs.k":{4:6-4:8}:"LO"
// CHECK-NEXT: fix-it:"{{.*}}naming_fixit_refs.k":{7:12-7:14}:"LO"
// CHECK-NEXT: fix-it:"{{.*}}naming_fixit_refs.k":{7:17-7:19}:"LO"
// CHECK-NEXT: naming_fixit_refs.k:5:6: warning [SC388W]: constant 'hi' is not UPPER_SNAKE_CASE; the convention is 'HI'
// CHECK-NEXT: naming_fixit_refs.k:11:9: warning [SC388W]: variable 'HI' is not snake_case; the convention is 'hi'
// CHECK-NEXT: naming_fixit_refs.k:15:8: warning [SC388W]: parameter 'Bad' is not snake_case; the convention is 'bad'
// CHECK-NEXT: fix-it:"{{.*}}naming_fixit_refs.k":{15:8-15:11}:"bad"
// CHECK-NEXT: fix-it:"{{.*}}naming_fixit_refs.k":{16:12-16:15}:"bad"
// CHECK-NOT: fix-it
