// `main` may take the argument count alone. The shape is Sema's to judge, so
// the backend's own warning for that list never reaches the user.
fn main(argc: i32) -> i32 {
    return argc - 1
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe 2>&1 | %FileCheck %s --allow-empty --implicit-check-not="warning ["
// RUN: %t.exe
