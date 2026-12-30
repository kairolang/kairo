// A library with a check that can fail and no handler: its symbol table defines
// nothing of the runtime's, and only what it leaves undefined asks for it.

@export("twice")
ffi "c" fn twice(x: i32) -> i32 {
    var a: [i32; 3] = [0, 2, 4]
    return a[x as usize]
}
