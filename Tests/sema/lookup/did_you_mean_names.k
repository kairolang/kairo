// An undeclared name gets a "did you mean" note for the name it most likely
// means: a parameter, a local, a function that takes the call's arguments
// over a closer one that does not, a name that differs only in case, three
// names tied (listed, no fix-it), and nothing past the spelling cap.

fn area(width: i32, height: i32) -> i32 {
    return widht * height
}

fn count_items() -> i32 {
    var total = 3
    return totl
}

fn grow_to(w: i32) -> i32 { return w }
fn grow_both(w: i32, h: i32) -> i32 { return w + h }

fn arity() -> i32 {
    return grow_bo(1, 2)
}

const MAX_ITEMS: i32 = 9

fn casing() -> i32 {
    return max_items
}

fn pan() -> i32 { return 1 }
fn pen() -> i32 { return 2 }
fn pin() -> i32 { return 3 }

fn tied() -> i32 {
    return pxn()
}

fn far() -> i32 {
    return zzzzqq
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error [" --implicit-check-not=R078N
// CHECK:      did_you_mean_names.k:7:12: error [R020E]: use of undeclared identifier 'widht'
// CHECK-NEXT: fix-it:"{{.*}}did_you_mean_names.k":{7:12-7:17}:"width"
// CHECK-NEXT: did_you_mean_names.k:7:12: note [R078N]: did you mean 'width'?
// CHECK-NEXT: did_you_mean_names.k:6:9: note [R078N]: 'width' is declared here
// CHECK:      did_you_mean_names.k:12:12: error [R020E]: use of undeclared identifier 'totl'
// CHECK-NEXT: fix-it:"{{.*}}did_you_mean_names.k":{12:12-12:16}:"total"
// CHECK-NEXT: did_you_mean_names.k:12:12: note [R078N]: did you mean 'total'?
// CHECK-NEXT: did_you_mean_names.k:11:9: note [R078N]: 'total' is declared here
// CHECK:      did_you_mean_names.k:19:12: error [R020E]: use of undeclared identifier 'grow_bo'
// CHECK-NEXT: fix-it:"{{.*}}did_you_mean_names.k":{19:12-19:19}:"grow_both"
// CHECK-NEXT: did_you_mean_names.k:19:12: note [R078N]: did you mean 'grow_both'?
// CHECK-NEXT: did_you_mean_names.k:16:4: note [R078N]: 'grow_both' is declared here
// CHECK:      did_you_mean_names.k:25:12: error [R020E]: use of undeclared identifier 'max_items'
// CHECK-NEXT: fix-it:"{{.*}}did_you_mean_names.k":{25:12-25:21}:"MAX_ITEMS"
// CHECK-NEXT: did_you_mean_names.k:25:12: note [R078N]: did you mean 'MAX_ITEMS'?
// CHECK-NEXT: did_you_mean_names.k:22:7: note [R078N]: 'MAX_ITEMS' is declared here
// CHECK:      did_you_mean_names.k:33:12: error [R020E]: use of undeclared identifier 'pxn'
// CHECK-NEXT: did_you_mean_names.k:33:12: note [R078N]: did you mean 'pan', 'pen' or 'pin'?
// CHECK-NEXT: did_you_mean_names.k:37:12: error [R020E]: use of undeclared identifier 'zzzzqq'
