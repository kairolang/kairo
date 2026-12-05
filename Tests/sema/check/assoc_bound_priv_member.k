// An associated type's bound (`type Map impl Show`) is met as any other
// conformance is: a `priv` member counts only for an `impl` declared in its
// own file. Kept declares `impl Show`, so a store whose Map is Kept
// conforms, and its witness reaches the priv `show` from this file. Loose
// is structural only, so a store whose Map is Loose does not: SC161E names
// the member that is not public, with the `pub` fix-it.

import self::inputs::assoc_bound_priv_lib::*

interface Store {
    type Map impl Show
    fn wrap(const self) -> Self::Map
}

class Good impl Store {
    type Map = Kept
    pub fn Good(self) { }
    pub fn wrap(const self) -> Kept { return Kept() }
}

class Bad {
    type Map = Loose
    pub fn Bad(self) { }
    pub fn wrap(const self) -> Loose { return Loose() }
}

fn <T impl Store> use_it(const s: T) -> i32 {
    var m = s.wrap()
    return m.show()
}

fn main() -> i32 {
    var g = Good()
    var b = Bad()
    return use_it(g) + use_it(b)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --implicit-check-not="error [" --implicit-check-not="warning ["
// DIAG: assoc_bound_priv_member.k:35:24: error [SC161E]: 'Bad' does not conform to 'Store': its associated type 'Map' is 'Loose', which does not meet the bounds 'Map' declares
// DIAG-NEXT: fix-it:"{{.*}}assoc_bound_priv_lib.k":{14:5-14:9}:"pub"
// DIAG-NEXT: assoc_bound_priv_member.k:27:5: note [I900N]: required by this bound
// DIAG-NEXT: assoc_bound_priv_member.k:11:5: note [I900N]: 'Map' and its bounds are declared here
// DIAG-NEXT: assoc_bound_priv_lib.k:14:13: note [I900N]: 'show' is declared here: a private or protected member implements a requirement only for an 'impl' declared in its own file
// Without Bad the program builds and runs: Kept's witness calls its priv show.
// RUN: rm -f %t.exe && rm -rf %t.d && mkdir -p %t.d/inputs
// RUN: cp %S/inputs/assoc_bound_priv_lib.k %t.d/inputs/
// RUN: sed -e 's/use_it(g) + use_it(b)/use_it(g)/' %s > %t.d/main.k
// RUN: %kairo %t.d/main.k -o %t.exe --cache-dir %t.d/c
// RUN: %t.exe; test $? -eq 7
