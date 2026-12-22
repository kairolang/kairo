// An object that keeps one GOT entry in the link: the address of a weak
// function nothing defines.
__asm__(".weak kairo_absent");

__attribute__((used, retain)) void *kairo_absent_address(void) {
    void *p;
    __asm__("movq kairo_absent@GOTPCREL(%%rip), %0" : "=r"(p));
    return p;
}
