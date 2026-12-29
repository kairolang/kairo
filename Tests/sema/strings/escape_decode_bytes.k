// The bytes each escape form decodes to, as lowering hands them to codegen:
// the one-letter escapes, octal with one to three digits, `\x` with exactly
// two hex digits, `\u` with four and `\U` with eight (each written as
// UTF-8, `\xff` and `\377` included), a raw segment copied as written, and
// adjacent segments joined with each segment's own raw-ness. The lengths
// after each literal are its bytes and its code points. A string pattern is
// decoded the same way.
fn take(const s: string) -> usize { return s.size() }
fn main() -> i32 {
    var n: usize = 0
    n += take("simple: \n\r\t\v\f\a\b")
    n += take("quotes: \' \" \\")
    n += take("octal: \0 \7 \12 \101 \377 \1019")
    n += take("hex: \x00 \x41 \x7f \xff \x4a4")
    n += take("u4: A é € ￿")
    n += take("u8: \U00000041 \U0001F600 \U0010FFFF")
    n += take(r"raw: \n \x41 \101 \\ end")
    n += take("utf8: é € 😀")
    n += take("chain: \x41" "\102" r"\n" "C")
    n += take(r"raw head \t" "cooked \t" r"raw \t")
    n += take("")
    n += take("" "tail\n")
    match "a\tb" {
        case "a\tb" { n += 1 }
        case "\x41" "\102" r"\n" { n += 2 }
        case r"\x41" { n += 3 }
        default { }
    }
    return (n % 251) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --print-ir -c -o /dev/null --emit-scope=inputs -A S025W | %FileCheck %s
// CHECK: __kairo_slit_t<16> __kairo_slit_15_{{[0-9a-f]+}} = {
// CHECK-NEXT: 15, "simple: \012\015\011\013\014\007\010"
// CHECK: __kairo_slit_t<14> __kairo_slit_13_{{[0-9a-f]+}} = {
// CHECK-NEXT: 13, "quotes: ' \" \\"
// CHECK: __kairo_slit_t<21> __kairo_slit_20_{{[0-9a-f]+}} = {
// CHECK-NEXT: 19, "octal: \000 \007 \012 A \303\277 A9"
// CHECK: __kairo_slit_t<17> __kairo_slit_16_{{[0-9a-f]+}} = {
// CHECK-NEXT: 15, "hex: \000 A \177 \303\277 J4"
// CHECK: __kairo_slit_t<17> __kairo_slit_16_{{[0-9a-f]+}} = {
// CHECK-NEXT: 11, "u4: A \303\251 \342\202\254 \357\277\277"
// CHECK: __kairo_slit_t<16> __kairo_slit_15_{{[0-9a-f]+}} = {
// CHECK-NEXT: 9, "u8: A \360\237\230\200 \364\217\277\277"
// CHECK: __kairo_slit_t<25> __kairo_slit_24_{{[0-9a-f]+}} = {
// CHECK-NEXT: 24, "raw: \\n \\x41 \\101 \\\\ end"
// CHECK: __kairo_slit_t<18> __kairo_slit_17_{{[0-9a-f]+}} = {
// CHECK-NEXT: 11, "utf8: \303\251 \342\202\254 \360\237\230\200"
// CHECK: __kairo_slit_t<13> __kairo_slit_12_{{[0-9a-f]+}} = {
// CHECK-NEXT: 12, "chain: AB\\nC"
// CHECK: __kairo_slit_t<26> __kairo_slit_25_{{[0-9a-f]+}} = {
// CHECK-NEXT: 25, "raw head \\tcooked \011raw \\t"
// CHECK: __kairo_slit_t<1> __kairo_slit_0_{{[0-9a-f]+}} = {
// CHECK-NEXT: 0, ""
// CHECK: __kairo_slit_t<6> __kairo_slit_5_{{[0-9a-f]+}} = {
// CHECK-NEXT: 5, "tail\012"
// CHECK: __kairo_slit_t<4> __kairo_slit_3_{{[0-9a-f]+}} = {
// CHECK-NEXT: 3, "a\011b"
// CHECK: ("a\011b"), 3) == 0
// CHECK: ("AB\\n"), 4) == 0
// CHECK: ("\\x41"), 4) == 0
