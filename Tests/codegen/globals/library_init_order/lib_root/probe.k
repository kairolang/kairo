// Library state a user global's initializer reads: init_count counts the
// dynamic initializers that ran, lib_seen is this TU's place in that order.
pub var init_count: i32 = 0

fn lib_init() -> i32 {
    init_count += 1
    return init_count
}

pub var lib_seen: i32 = lib_init()
