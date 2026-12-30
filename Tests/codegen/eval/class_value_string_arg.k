// A string literal written in an eval class value
// argument is a compile-time value whose identity is its decoded bytes,
// so `Widget<Config(4, "small")>` is `Widget<SMALL>` when SMALL is built
// by that same constructor call over the same literals: one Kairo type
// (assignable both ways) and one C++ specialization. C++ gets the string
// built over its bytes, one constant object per content, the same object wherever it is
// spelled, so the two class-type template arguments are equivalent there too.

pub struct Config {
    pub var size: i32
    pub var label: string
    eval fn Config(self, size: i32, label: string) {
        self.size = size
        self.label = label
    }
}

eval SMALL = Config(4, "small")

class <eval C: Config> Widget {
    fn Widget(self) { }
    fn size(const self) -> i32 { return C.size }
    fn label_len(const self) -> usize { return C.label.size() }
}

fn main() -> i32 {
    var a = Widget<Config(4, "small")>()
    var b: Widget<SMALL> = a                        // the same type
    var c: Widget<Config(4, "sm" "all")> = b        // the same bytes
    var d = Widget<Config(2, "é!")>()                 // multi-byte: 3 bytes, 2 codepoints
    // A long literal is one named constant object, as a short one is.
    var l = Widget<Config(1, "abcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghijabcdefghij")>()
    return c.size() + (a.label_len() as i32) + d.size() + (d.label_len() as i32) + (l.label_len() as i32) - 290
        // 4 + 5 + 2 + 3 + 300 - 290 == 24
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// RUN: { %kairo %s --print-ir 2>&1 || true; } | %FileCheck %s --check-prefix=IR
// IR-LABEL: CODEGEN C++: {{.*}}class_value_string_arg.k
// IR:      inline constexpr::__kairo_slit_t<301> __kairo_slit_300_{{[0-9a-f]+}} = {
// IR:      template< ::class_value_string_arg::Config C> class Widget {
// IR:      ::class_value_string_arg::Widget< ::class_value_string_arg::Config {
// IR-NEXT: typename::class_value_string_arg::Config::__kairo_mw {
// IR-NEXT: }
// IR-NEXT: , 4, ::builtin::string::string( ::__kairo_slit_5_{{[0-9a-f]+}}.b, 5, 5)
// IR-NEXT: }
// IR-NEXT: > a = ::class_value_string_arg::Widget< ::class_value_string_arg::Config {
// IR-NEXT: typename::class_value_string_arg::Config::__kairo_mw {
// IR-NEXT: }
// IR-NEXT: , 4, ::builtin::string::string( ::__kairo_slit_5_{{[0-9a-f]+}}.b, 5, 5)
// IR-NEXT: }
// IR-NEXT: >();
// IR-NEXT: ::class_value_string_arg::Widget< ::class_value_string_arg::Config {
// IR-NEXT: typename::class_value_string_arg::Config::__kairo_mw {
// IR-NEXT: }
// IR-NEXT: , 4, ::builtin::string::string( ::__kairo_slit_5_{{[0-9a-f]+}}.b, 5, 5)
// IR-NEXT: }
// IR-NEXT: > b = a;
// IR-NEXT: ::class_value_string_arg::Widget< ::class_value_string_arg::Config {
// IR-NEXT: typename::class_value_string_arg::Config::__kairo_mw {
// IR-NEXT: }
// IR-NEXT: , 4, ::builtin::string::string( ::__kairo_slit_5_{{[0-9a-f]+}}.b, 5, 5)
// IR-NEXT: }
// IR-NEXT: > c = b;
// IR-NEXT: ::class_value_string_arg::Widget< ::class_value_string_arg::Config {
// IR-NEXT: typename::class_value_string_arg::Config::__kairo_mw {
// IR-NEXT: }
// IR-NEXT: , 2, ::builtin::string::string( ::__kairo_slit_3_{{[0-9a-f]+}}.b, 3, 2)
// IR-NEXT: }
// IR-NEXT: > d = ::class_value_string_arg::Widget< ::class_value_string_arg::Config {
// IR-NEXT: typename::class_value_string_arg::Config::__kairo_mw {
// IR-NEXT: }
// IR-NEXT: , 2, ::builtin::string::string( ::__kairo_slit_3_{{[0-9a-f]+}}.b, 3, 2)
// IR-NEXT: }
// IR-NEXT: >();
// IR-NEXT: ::class_value_string_arg::Widget< ::class_value_string_arg::Config {
// IR-NEXT: typename::class_value_string_arg::Config::__kairo_mw {
// IR-NEXT: }
// IR-NEXT: , 1, ::builtin::string::string( ::__kairo_slit_300_{{[0-9a-f]+}}.b, 300, 300)
// IR-NEXT: }
// IR-NEXT: > l = ::class_value_string_arg::Widget< ::class_value_string_arg::Config {
// IR-NEXT: typename::class_value_string_arg::Config::__kairo_mw {
// IR-NEXT: }
// IR-NEXT: , 1, ::builtin::string::string( ::__kairo_slit_300_{{[0-9a-f]+}}.b, 300, 300)
// IR-NEXT: }
// IR-NEXT: >();

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 24
