// Shared by the no-OS main-argument run tests (no RUN line). A main that
// takes C's three parameters reports what the start code passed, through
// crash!, which the runtime writes to the serial port or the board's UART.
// -D NOENV takes argc and argv alone.

import std::c_char

eval if defined!(NOENV) {
    fn main(argc: i32, argv: unsafe *(unsafe *c_char)) -> i32 {
        crash!(f"argc={argc} argv null={argv as usize == 0}, done")
    }
} else {
    fn main(argc: i32, argv: unsafe *(unsafe *c_char), envp: unsafe *(unsafe *c_char)) -> i32 {
        crash!(f"argc={argc} argv null={argv as usize == 0} envp null={envp as usize == 0}, done")
    }
}
