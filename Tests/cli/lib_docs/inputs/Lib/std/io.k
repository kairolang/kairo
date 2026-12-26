/// --- The Kairo Project --------------------------------- Lib/std/io.k --- ///
///
///   The library of the documentation generator's tests: declarations around
///   and inside an `eval if`.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

priv eval BARE: bool = !defined!(__unix__)

/// Counts the bytes written.
pub class Counter {
    /// The number of bytes.
    pub var bytes: usize

    /// Adds `n` bytes.
    ///
    /// \param n the bytes written
    /// \returns the new count
    pub fn add(self, n: usize) -> usize {
        self.bytes += n
        return self.bytes
    }
}

eval if BARE {
    @unavailable("a bare machine has no console")
    pub fn show(const s: string)

    /// A bare machine has no log.
    @unavailable("a bare machine has no log")
    pub fn note(const s: string)
} else {
    /// Writes `s` to the log.
    pub fn note(const s: string)


    /// Writes `s`.
    ///
    /// The call does two things:
    /// - it writes the text
    /// - it writes a newline
    pub fn show(const s: string) {
        eval if defined!(__linux__) {
            write_text(s)
        }
    }
}

eval if defined!(__linux__) {
    /// The file descriptor of the terminal.
    pub fn terminal() -> i32 {
        return 0
    }
}

priv fn write_text(const s: string) { }

/// Ends the output.
pub fn finish() { }
