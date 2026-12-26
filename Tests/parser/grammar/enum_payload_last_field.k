// The last field of a variant payload written over several lines takes no
// comma.

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.cache 2>&1 | %FileCheck %s --check-prefix=OK --allow-empty
// RUN: %t.exe
// OK-NOT: error

enum Message {
    Quit,
    Move {
        x: i32,
        y: i32
    },
    Write {
        code: i32
    }
}

fn read(m: Message) -> i32 {
    match m {
        case .Quit { return 0 }
        case .Move(const x, const y) { return x + y }
        case .Write(const code) { return code }
    }
}

fn main() -> i32 {
    return read(Message::Move{x: 1, y: 2}) + read(Message::Write{code: 4}) - 7
}
