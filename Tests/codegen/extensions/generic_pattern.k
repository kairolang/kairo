// generic_pattern.k -- exit 9
struct <T> Box  { var v: T; }
struct <T> Wrap { var inner: T; }

extend <T> Wrap<Box<T>> {
    fn unbox(const self) -> T { return self.inner.v; }
}

fn main() -> i32 {
    var w = Wrap<Box<i32>> { inner: Box<i32> { v: 9 } };
    return w.unbox();
}

// --- lit wiring -----------------------------------------------------------
// The extension's target is a PATTERN, `Wrap<Box<T>>`, so `self` is typed
// with it (not Wrap over Wrap's own T) and the field step `self.inner` reads
// through the receiver's args: Box<T>, whose `.v` is T. Before, `.v` was
// R051E ("'T' has no members").

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: error

// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX:      friend struct::generic_pattern::__kairo_ext_Wrap__of_generic_upattern__Box_l_u_ukairo_uft0_g;
// CXX:      template<class T> static T unbox(const::generic_pattern::Wrap< ::generic_pattern::Box<T>> * self) noexcept;
// CXX:      template<class T> inline T __kairo_ext_Wrap__of_generic_upattern__Box_l_u_ukairo_uft0_g::unbox(const::generic_pattern::Wrap< ::generic_pattern::Box<T>> * self) noexcept {
// CXX:      return::generic_pattern::__kairo_ext_Wrap__of_generic_upattern__Box_l_u_ukairo_uft0_g::unbox<signed int>((__builtin_addressof(w)));
// CXX:      template signed int({{ *}}::generic_pattern::__kairo_ext_Wrap__of_generic_upattern__Box_l_u_ukairo_uft0_g::unbox<signed int>)(const::generic_pattern::Wrap< ::generic_pattern::Box<signed int>> *);

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 9
