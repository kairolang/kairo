// b.write(f"...") writes the f-string's text and puts straight onto b:
// b bound once by reference, one reserve of the f-string's bound, the
// puts on b, and no buffer, no finish() and no write() of a string.

@no_inline fn into_local(i: i32) -> usize {
    var b = FmtBuf()
    b.write(f"x = {i}")
    return b.len
}

@no_inline fn into_ptr(p: *FmtBuf, s: string, d: f64) {
    p->write(f"{s}:{d}")
}

fn main() -> i32 {
    var b = FmtBuf()
    into_ptr(&b, "k", 0.5)
    return (into_local(7) + b.len) as i32
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s -w --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR

// IR-LABEL: into_local(signed int i) noexcept {
// IR-NOT: FmtBuf({{[0-9]}}
// IR: auto{{ *}}&&{{ *}}[[B:__kairo_fmt[0-9]+]] ={{ *\(?}}b{{\)?}};
// IR-NOT: FmtBuf({{[0-9]}}
// IR: [[B]].reserve(15);
// IR-NEXT: [[B]].text(
// IR-NEXT: [[B]].put_i32(
// IR-NOT: finish(
// IR-NOT: .write(
// IR-LABEL: into_ptr({{.*}}) noexcept {
// IR-NOT: FmtBuf({{[0-9]}}
// IR: auto{{ *}}&&{{ *}}[[P:__kairo_fmt[0-9]+]] ={{.*}}p{{\)*}};
// IR: [[P]].reserve({{.*}}size()
// IR: [[P]].put_str(
// IR: [[P]].put_f64(
// IR-NOT: finish(
// IR-NOT: .write(
// IR-LABEL: main() noexcept {
