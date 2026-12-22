// A pack-expanded variant's payload union is written for an enum nested in a
// class too, when no enum is declared at file scope.
class Box {
    enum <T, ...E> V {
        Ok { v: T },
        Err { e: E }...
    }
}

fn read(v: Box::V<i32, i64>) -> i32 = match v {
    case .Ok(var v) => v
    case .Err(var e) => e as i32
}

fn main() -> i32 {
    var ok  = read(Box::V<i32, i64>::Ok { v: 3 })
    var err = read(Box::V<i32, i64>::Err { e: 4 as i64 })
    return ok + err - 7
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
