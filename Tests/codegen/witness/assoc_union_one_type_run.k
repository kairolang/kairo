// A witness of `EqHash = Eq + Hash` supplies the one `Of` both interfaces
// name, and a generic body calls both through it.

struct User { var id: i64; var age: i64 }

interface Eq   { type Of; static fn eq(a: Self::Of, b: Self::Of) -> bool }
interface Hash { type Of; static fn hash(a: Self::Of) -> i64 }
interface EqHash derives Eq + Hash { }

class UserKey impl EqHash {
    type Of = User
    static fn eq(a: User, b: User) -> bool = a.id == b.id
    static fn hash(a: User) -> i64 = a.id * 31
}

fn <W impl EqHash> check_same(a: W::Of, b: W::Of) -> bool {
    var e = W::eq(a, b)
    return e && W::hash(a) == W::hash(b)
}

fn main() -> i32 {
    var u1 = User { id: 1, age: 30 }
    var u2 = User { id: 1, age: 20 }
    var u3 = User { id: 2, age: 20 }
    if !check_same<UserKey>(u1, u2) || check_same<UserKey>(u1, u3) {
        return 1
    }

    return 42
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 42
