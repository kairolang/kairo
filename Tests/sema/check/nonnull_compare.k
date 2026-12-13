// A safe pointer `*T` is never null (pointers.mdx), so comparing one with
// `&null` has a fixed answer: SC403W, on by default. `==` is always false,
// `!=` always true, with the literal on either side. The note points at the
// declaration the operand reads and the fix-it makes its type `*T?`. Not
// reported: `*T?`, `unsafe *T`, the raw-pointer form of the test, and a
// generic parameter's type. -Wno-nonnull-compare and -A SC403W turn it off;
// -Werror makes it an error.

struct Link {
    var next: *i32
    fn Link(self, n: *i32) { self.next = n } }

fn give(p: *i32) -> *i32 { return p }

fn param(p: *i32) -> bool { return p != &null }

fn <T> generic_ptr(p: *T) -> bool { return p != &null }

fn main() -> i32 {
    var x = 1
    var p: *i32 = &x
    var c: *const i32 = const &x
    var q: *i32? = &x
    var r: unsafe *i32 = &null
    var l = Link(&x)
    var a = p == &null
    var b = &null != p
    var d = give(p) == &null
    var e = c != &null
    var f = l.next == &null
    var g = (p) == &null
    var h = q == &null
    var i = r == &null
    var j = unsafe (p as unsafe *i32) == &null
    var k = generic_ptr(p) || param(p)
    return 0
}

// --- lit wiring -----------------------------------------------------------

// RUN: %kairo %s --type-check-only 2>&1 | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG: {{.*}}:15:36: warning [SC403W]: comparing a safe pointer with '&null' is always true; '*i32' is never null
// DIAG-NEXT: fix-it:"{{.*}}":{15:17-15:17}:"?"
// DIAG-NEXT: {{.*}}:15:13: note [SC403N]: 'p' is declared '*i32' here; a pointer that may be absent is '*i32?'
// DIAG: {{.*}}:26:13: warning [SC403W]: comparing a safe pointer with '&null' is always false; '*i32' is never null
// DIAG-NEXT: fix-it:"{{.*}}":{21:16-21:16}:"?"
// DIAG-NEXT: {{.*}}:21:12: note [SC403N]: 'p' is declared '*i32' here; a pointer that may be absent is '*i32?'
// DIAG: {{.*}}:27:13: warning [SC403W]: comparing a safe pointer with '&null' is always true; '*i32' is never null
// DIAG-NEXT: fix-it:"{{.*}}":{21:16-21:16}:"?"
// DIAG-NEXT: {{.*}}:21:12: note [SC403N]: 'p' is declared '*i32' here; a pointer that may be absent is '*i32?'
// DIAG: {{.*}}:28:13: warning [SC403W]: comparing a safe pointer with '&null' is always false; '*i32' is never null
// DIAG-NEXT: fix-it:"{{.*}}":{13:25-13:25}:"?"
// DIAG-NEXT: {{.*}}:13:21: note [SC403N]: 'give' is declared to return '*i32' here; a pointer that may be absent is '*i32?'
// DIAG: {{.*}}:29:13: warning [SC403W]: comparing a safe pointer with '&null' is always true; '*const i32' is never null
// DIAG-NEXT: fix-it:"{{.*}}":{22:22-22:22}:"?"
// DIAG-NEXT: {{.*}}:22:12: note [SC403N]: 'c' is declared '*const i32' here; a pointer that may be absent is '*const i32?'
// DIAG: {{.*}}:30:13: warning [SC403W]: comparing a safe pointer with '&null' is always false; '*i32' is never null
// DIAG-NEXT: fix-it:"{{.*}}":{10:19-10:19}:"?"
// DIAG-NEXT: {{.*}}:10:15: note [SC403N]: 'next' is declared '*i32' here; a pointer that may be absent is '*i32?'
// DIAG: {{.*}}:31:14: warning [SC403W]: comparing a safe pointer with '&null' is always false; '*i32' is never null
// DIAG-NEXT: fix-it:"{{.*}}":{21:16-21:16}:"?"
// DIAG-NEXT: {{.*}}:21:12: note [SC403N]: 'p' is declared '*i32' here; a pointer that may be absent is '*i32?'

// RUN: %kairo %s --type-check-only -Wno-nonnull-compare 2>&1 | %FileCheck %s --check-prefix=OFF --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// RUN: %kairo %s --type-check-only -A SC403W 2>&1 | %FileCheck %s --check-prefix=OFF --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
// OFF-NOT: SC403

// RUN: not %kairo %s --type-check-only -Werror 2>&1 | %FileCheck %s --check-prefix=WERROR
// WERROR: {{.*}}:15:36: error [SC403{{[WE]}}]: comparing a safe pointer with '&null' is always true
