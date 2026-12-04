// The compiler's stdout and stderr end lines with LF alone on every host. On
// Windows both start in the C runtime's text mode, which writes every `\n`
// as `\r\n`; a dump then differs byte for byte from the same dump on Linux,
// and `grep | diff` or a byte count over it breaks.

fn main() -> i32 {
    return missing
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --syntax-only --print-ast=tree | python3 -c "import sys; d=sys.stdin.buffer.read(); sys.exit(not d or b'\r' in d)"
// RUN: { %kairo %s --type-check-only 2>&1 >/dev/null || true; } | python3 -c "import sys; d=sys.stdin.buffer.read(); sys.exit(b'R0' not in d or b'\r' in d)"
