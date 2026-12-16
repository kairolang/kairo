// A variant is built through a constructor whose first argument is a tag
// type carrying the variant's index, `E(::__kairo_adt_variant<I>, ...)`. The
// preamble declares the tag and every constructor takes it, with no
// remaining use of the old spelling.

enum Shape { Dot, Line { len: i32 }, Name { s: string } }

fn size(s: Shape) -> i32 = match s {
    case .Dot => 0
    case .Line(var len) => len
    case .Name(var s) => s.size() as i32
}

fn main() -> i32 {
    return size(Shape::Line { len: 2 }) + size(Shape::Dot)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --print-cxx 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX:       template<unsigned int I> struct __kairo_adt_variant {
// CXX:       constexpr Shape(::__kairo_adt_variant<0>) noexcept : __kairo_tag(__kairo_Tag::Dot) {
// CXX:       constexpr Shape(::__kairo_adt_variant<1>, signed int len) noexcept
// CXX:       constexpr Shape(::__kairo_adt_variant<2>, F&& f) noexcept

// RUN: { %kairo %s --type-check-only --print-cxx 2>&1 || true; } | %FileCheck %s --check-prefix=OLD
// OLD-NOT:   __kairo_vt
