/* A divide by zero the CPU sees (#DE): Kairo's own division is checked and
 * never faults. The volatile keeps the compiler from folding it. */
int fault_divide(int n) {
    volatile int zero = 0;
    return n / zero;
}
