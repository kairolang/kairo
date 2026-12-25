/* the record that says an object was compiled from Kairo code */
#ifdef __APPLE__
__attribute__((used, section("__DATA,__kairo_abi")))
#else
__attribute__((used, section("__kairo_abi")))
#endif
const char kairo_note[] = "\x7f" "KABI\x02\x01";
