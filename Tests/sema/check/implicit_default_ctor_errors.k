// The implicit default constructor exists only when every base and field
// can be built from nothing; a `bool` field stays unset to its first read.
// A field whose type has no default (a record with none) is an error at
// the record itself, and a use of the record, or of one holding it, is no
// second error. A `const` field with no initializer, or a base with no
// default, is reported at a use (`var x: R`, `R()`) instead. Any declared
// constructor -- a transfer one included -- means there is no implicit one
// at all, as in C++. A dependent field answers per instance, so a generic
// record is only refused where its own non-dependent fields refuse it.

struct HasBool { var ok: bool }
struct HasConst { const k: i32 }
class Arg { pub var a: i32
    fn Arg(self, a: i32) { self.a = a } }
struct HoldsArg { var a: Arg }
struct Deep { var h: HasBool }          // through another implicit one
class NoDefBase { pub var a: Arg }
class Kid derives NoDefBase { }
class CopyOnly {
    pub var n: i32
    @copy fn CopyOnly(self, const other: Self) = default
}
class <T> GenBool { pub var t: T  pub var flag: bool }
struct Fine { var n: i32  var ok: bool = true  const k: i32 = 3 }

class Ctor {
    pub var d: Deep
    fn Ctor(self) { }
}

fn main() -> i32 {
    var a: HasBool
    var b: HasConst
    var c: HoldsArg
    var d: Deep
    var e: Kid
    var f: CopyOnly
    var g: GenBool<i32>
    var h = HasBool()
    var i: [HasBool; 2]
    var ok: Fine                        // ok
    if a.ok { return 1 }
    return 0
}

// --- lit wiring ---

// BEGIN-GENERATED-CHECKS(DIAG) mode=diag -- regenerate with Tests/gen_checks.py, do not hand-edit
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG: {{.*}}:15:8: error [SC371E]: 'HoldsArg' declares no constructor, so field 'a' needs a default, and 'Arg' has no default constructor (declare 'fn Arg(self)')
// DIAG-NEXT: fix-it:"{{.*}}":{15:29-15:29}:" = ..."
// DIAG-NEXT: {{.*}}:15:19: note [SC371N]: 'a' is declared here without an initializer; give it an initializer
// DIAG: {{.*}}:17:7: error [SC371E]: 'NoDefBase' declares no constructor, so field 'a' needs a default, and 'Arg' has no default constructor (declare 'fn Arg(self)')
// DIAG-NEXT: fix-it:"{{.*}}":{17:33-17:33}:" = ..."
// DIAG-NEXT: {{.*}}:17:23: note [SC371N]: 'a' is declared here without an initializer; give it an initializer, or declare a constructor of 'NoDefBase' that sets it
// DIAG: {{.*}}:28:8: error [SC173E]: constructor of 'Ctor' does not initialize field 'd', and 'Deep' has no default constructor: the implicit one cannot build field 'h', which has no initializer ('HasBool' has no default constructor: the implicit one cannot build field 'ok', which has no initializer ('bool' has no zero state: a default would have to guess true or false))
// DIAG-NEXT: {{.*}}:27:9: note [I900N]: 'd' is declared here without an initializer; assign it whole in every constructor ('self.d = ...'), or give it one
// DIAG: {{.*}}:42:8: error [SC179E]: 'a.ok' is used before it is set
// DIAG-NEXT: {{.*}}:32:9: note [SC179N]: 'a.ok' is left unset here, and 'bool' has no zero state: a default would have to guess true or false; set it on every path before this use
// DIAG-NEXT: {{.*}}:11:18: note [SC179N]: 'ok' is declared here without an initializer
// END-GENERATED-CHECKS(DIAG)
