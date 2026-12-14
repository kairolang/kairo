// A second level: the header is read with `sse4.2`.

@set_file_target("sse4.2")

ffi "c" import "level.h"

eval if defined!(LEVEL_SSE42) {
    pub eval LEVEL: i32 = 1
} else {
    pub eval LEVEL: i32 = 0
}
