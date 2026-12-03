// The implicit default constructor exists only when every base and field
// can be built from nothing. A field with no initializer whose type has no
// default (bool, a record with none) is an error at the record itself, and
// a use of the record, or of one holding it, is no second error. A `const`
// field with no initializer, or a base with no default, is reported at a
// use (`var x: R`, `R()`) instead. Any declared constructor -- a transfer
// one included -- means there is no implicit one at all, as in C++. A
// dependent field answers per instance, so a generic record is only
// refused where its own non-dependent fields refuse it.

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
    return 0
}

// --- lit wiring ---

// BEGIN-GENERATED-CHECKS(DIAG) mode=diag -- regenerate with Tests/gen_checks.py, do not hand-edit
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG: {{.*}}:11:8: error [SC371E]: 'HasBool' declares no constructor, so field 'ok' needs a default, and 'bool' has no zero state: a default would have to guess true or false
// DIAG-NEXT: fix-it:"{{.*}}":{11:30-11:30}:" = false"
// DIAG-NEXT: {{.*}}:11:18: note [SC371N]: 'ok' is declared here without an initializer; give it an initializer
// DIAG: {{.*}}:15:8: error [SC371E]: 'HoldsArg' declares no constructor, so field 'a' needs a default, and 'Arg' has no default constructor (declare 'fn Arg(self)')
// DIAG-NEXT: fix-it:"{{.*}}":{15:29-15:29}:" = ..."
// DIAG-NEXT: {{.*}}:15:19: note [SC371N]: 'a' is declared here without an initializer; give it an initializer
// DIAG: {{.*}}:17:7: error [SC371E]: 'NoDefBase' declares no constructor, so field 'a' needs a default, and 'Arg' has no default constructor (declare 'fn Arg(self)')
// DIAG-NEXT: fix-it:"{{.*}}":{17:33-17:33}:" = ..."
// DIAG-NEXT: {{.*}}:17:23: note [SC371N]: 'a' is declared here without an initializer; give it an initializer, or declare a constructor of 'NoDefBase' that sets it
// DIAG: {{.*}}:23:11: error [SC371E]: 'GenBool' declares no constructor, so field 'flag' needs a default, and 'bool' has no zero state: a default would have to guess true or false
// DIAG-NEXT: fix-it:"{{.*}}":{23:53-23:53}:" = false"
// DIAG-NEXT: {{.*}}:23:39: note [SC371N]: 'flag' is declared here without an initializer; give it an initializer, or declare a constructor of 'GenBool' that sets it
// DIAG: {{.*}}:33:5: error [SC179E]: 'b' is declared without an initializer, and 'HasConst' has no default constructor: the implicit one cannot give const field 'k' a value, and it has no initializer; Kairo has no uninitialized variables
// DIAG-NEXT: fix-it:"{{.*}}":{33:20-33:20}:" = ..."
// DIAG: {{.*}}:37:5: error [SC179E]: 'f' is declared without an initializer, and 'CopyOnly' has no default constructor (declare 'fn CopyOnly(self)'); Kairo has no uninitialized variables
// DIAG-NEXT: fix-it:"{{.*}}":{37:20-37:20}:" = ..."
// END-GENERATED-CHECKS(DIAG)
