// An f-string passed to a `const string` parameter is built in a FmtBuf
// declared just before its statement and passed as its view(): no finish(),
// no heap string. A by-value string parameter still gets the string.

@no_inline fn take(const s: string) -> usize {
    return s.size()
}

@no_inline fn own(s: string) -> usize {
    return s.size()
}

@no_inline fn use_view(i: i32) -> usize {
    return take(f"x = {i}")
}

@no_inline fn later(i: i32) -> usize {
    var n: usize = 1
    n += take(f"y = {i}")
    return n
}

@no_inline fn use_owned(i: i32) -> usize {
    return own(f"x = {i}")
}

fn main() -> i32 {
    return (use_view(1) + later(3) + use_owned(2)) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -w --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR

// IR-LABEL: use_view(signed int i) noexcept {
// IR-NEXT: FmtBuf [[H:__kairo_fmt[0-9]+]] = {{.*}}FmtBuf();
// IR: auto{{ *}}&&{{ *}}[[B:__kairo_fmt[0-9]+]] ={{ *\(?}}[[H]]{{\)?}};
// IR-NEXT: [[B]].clear();
// IR: [[B]].reserve(15);
// IR: [[B]].put_i32(
// IR-NEXT: [[B]].view();
// IR-NOT: finish(
// IR-LABEL: later(signed int i) noexcept {
// IR-NEXT: {{.*}} n ={{.*}};
// IR-NEXT: FmtBuf [[L:__kairo_fmt[0-9]+]] = {{.*}}FmtBuf();
// IR: view();
// IR-LABEL: use_owned(signed int i) noexcept {
// IR: FmtBuf(15)
// IR: finish();
// IR-NOT: view();
// IR-LABEL: main() noexcept {
