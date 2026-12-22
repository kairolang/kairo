// A backend error whose note names a function anchored on the last bytes of
// the file: the name is longer than what is left of the file, and the error
// is reported. The program is a file of its own, since what follows its last
// function decides how much is left.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: not %kairo %S/inputs/note_end_of_file.k -o %t.exe 2>&1 | %FileCheck %s --implicit-check-not="Internal Compiler Error"
// CHECK: error [CL001E]: ambiguous conversion from derived class 'Both' to base class
