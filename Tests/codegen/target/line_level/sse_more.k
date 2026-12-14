// The same line and the same header as sse_line.k: one parse serves both.

@set_file_target("sse4.2")

ffi "c" import "level.h"

eval if defined!(LEVEL_SSE42) {
    pub eval MORE: i32 = 1
} else {
    pub eval MORE: i32 = 0
}
