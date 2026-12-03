pub {
    pub fn a() {}
}
fn main() {}

// --- lit wiring ---
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: :2:5: error [S100E]: explicit visibility is not allowed inside a visibility group
// CHECK: :2:5: note [S100N]: every member of this group already has the group's visibility
