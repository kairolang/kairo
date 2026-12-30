// A warning raised to an error is printed with the letter of an error, and
// --explain finds the warning's entry under it: it says so, and how to bring
// the code down again. The warning's own code has no such line

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// An error by default
// RUN: %kairo --explain SC520E | %FileCheck %s --check-prefix=LINE
// LINE: SC520E is the warning SC520W, raised to an error.
// LINE: -A SC520W allows it
// LINE: a line that reads as the rest of the line above

// Raised by the command line
// RUN: %kairo --explain SC268E | %FileCheck %s --check-prefix=UNUSED
// UNUSED: SC268E is the warning SC268W, raised to an error.
// UNUSED: expression result unused

// The warning's code, and an error with an entry of its own
// RUN: %kairo --explain SC520W | %FileCheck %s --check-prefix=OWN --implicit-check-not="raised to"
// OWN: a line that reads as the rest of the line above
// RUN: %kairo --explain SC028E | %FileCheck %s --check-prefix=ERR --implicit-check-not="raised to"
// ERR: cannot convert to the expected type

// No code of that number
// RUN: { %kairo --explain SC999E 2>&1 || true; } | %FileCheck %s --check-prefix=NONE
// NONE: error: unknown diagnostic code 'SC999E'
