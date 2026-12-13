/* inputs/threads_la_ebs.k's FAULT case (no RUN line): a break instruction,
 * the CPU exception BRK (Ecode 12). */
void threads_la_trap(void) { __asm__ volatile("break 0"); }
