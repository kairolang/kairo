// The specs that name a part with nothing to do: '#' on an integer with no base letter, '0' beside an alignment, a
// byte asked for a base other than hex, and '?' beside anything but a fill, an alignment and a width. Each is
// SC036E and names the part; '#' and '0' carry the fix-it that removes them.

fn integers(n: i32, u: u64) {
    var a = f"{n:#}"
    var b = f"{u:>+#8}"
    var c = f"{n:<05}"
    var d = f"{u:*^#010x}"
}

fn floats(v: f64) {
    var a = f"{v:>08.2}"
    var b = f"{v:<0e}"
}

fn bytes(b: byte) {
    var a = f"{b:o}"
    var c = f"{b:b}"
    var d = f"{b:08}"
}

fn debug(n: i32, v: f64, s: string) {
    var a = f"{s:05?}"
    var b = f"{s:.3?}"
    var c = f"{n:+?}"
    var d = f"{n:#?}"
    var e = f"{v:e?}"
    var g = f"{s:??}"
}

fn accepted(n: i32, v: f64, s: string, b: byte) -> string {
    return f"{n:#x}{n:05}{n:0<5}{v:+08.2e}{b:#}{b:>4X}{s:?}{s:>8?}{s:*^?}{s:?>8}"
}

// --- lit wiring ---
// RUN: { %kairo %s --cmax-errors=0 --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: .k:6:18: error [SC036E]: invalid format spec '#' for a value of type 'i32': '#' writes the prefix of 'x', 'X', 'o' or 'b', and the spec names none; remove the '#'
// CHECK-NEXT: fix-it:"{{.*}}fstring_spec_rules_diag.k":{6:18-6:19}:""
// CHECK: .k:7:18: error [SC036E]: {{.*}}'#' writes the prefix
// CHECK-NEXT: fix-it:"{{.*}}fstring_spec_rules_diag.k":{7:20-7:21}:""
// CHECK: .k:8:18: error [SC036E]: invalid format spec '<05' for a value of type 'i32': '0' pads with zeros after the sign, so an alignment does not apply; remove the '0'
// CHECK-NEXT: fix-it:"{{.*}}fstring_spec_rules_diag.k":{8:19-8:20}:""
// CHECK: .k:9:18: error [SC036E]: {{.*}}'0' pads with zeros
// CHECK-NEXT: fix-it:"{{.*}}fstring_spec_rules_diag.k":{9:21-9:22}:""
// CHECK: .k:13:18: error [SC036E]: {{.*}}'0' pads with zeros
// CHECK-NEXT: fix-it:"{{.*}}fstring_spec_rules_diag.k":{13:19-13:20}:""
// CHECK: .k:14:18: error [SC036E]: {{.*}}'0' pads with zeros
// CHECK-NEXT: fix-it:"{{.*}}fstring_spec_rules_diag.k":{14:19-14:20}:""
// CHECK: .k:18:18: error [SC036E]: {{.*}}a byte takes width, alignment, '#', 'x' and 'X' only
// CHECK: .k:19:18: error [SC036E]: {{.*}}a byte takes width, alignment, '#', 'x' and 'X' only
// CHECK: .k:20:18: error [SC036E]: {{.*}}a byte takes width, alignment, '#', 'x' and 'X' only
// CHECK: .k:24:18: error [SC036E]: {{.*}}'?' takes width, fill and alignment only; '0' does not apply
// CHECK: .k:25:18: error [SC036E]: {{.*}}'?' takes width, fill and alignment only; precision does not apply
// CHECK: .k:26:18: error [SC036E]: {{.*}}'?' takes width, fill and alignment only; '+' does not apply
// CHECK: .k:27:18: error [SC036E]: {{.*}}'?' takes width, fill and alignment only; '#' does not apply
// CHECK: .k:28:18: error [SC036E]: {{.*}}unexpected characters after the format type
// CHECK: .k:29:18: error [SC036E]: {{.*}}unexpected characters after the format type
