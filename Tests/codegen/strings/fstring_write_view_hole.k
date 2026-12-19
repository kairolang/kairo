// b.write(f"...") with a string hole whose bytes may be b's own: the
// hole keeps the string form, so the reserve that moves b's spilled block
// cannot leave the hole reading the old one. A literal or a plain name
// stays a direct write. A type deriving FmtBuf keeps the string form.

class MyBuf derives FmtBuf {
    fn MyBuf(self) {
        FmtBuf::FmtBuf(self)
    }
}

@no_inline fn self_view(b: *FmtBuf) {
    b->write(f"{b->view()}!")
}

@no_inline fn by_name(b: *FmtBuf, const s: string) {
    b->write(f"<{s}>")
}

@no_inline fn derived(m: *MyBuf, i: i32) {
    m->write(f"i={i}")
}

fn main() -> i32 {
    var b = FmtBuf()
    for var k: i32 = 0; k < 30; ++k {
        b.write("0123456789")
    }

    self_view(&b)
    var s = b.view()
    if s.size() != 601 || s.data()[600] != '!' as u8 || s.data()[300] != '0' as u8 {
        return 1
    }

    var c = FmtBuf()
    by_name(&c, "ab")
    if c.view() != "<ab>" {
        return 2
    }

    var m = MyBuf()
    derived(&m, 7)
    if m.view() != "i=7" {
        return 3
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -w -O0 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -O2 -o %t.exe --cache-dir %t.d
// RUN: %t.exe
// RUN: { %kairo %s -w --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=IR

// IR-LABEL: self_view({{.*}}) noexcept {
// IR: write(
// IR: finish()
// IR-LABEL: by_name({{.*}}) noexcept {
// IR-NOT: finish()
// IR: reserve(
// IR: put_str(
// IR-LABEL: derived({{.*}}) noexcept {
// IR-NOT: reserve(
// IR: write(
// IR: finish()
// IR-LABEL: main() noexcept {
