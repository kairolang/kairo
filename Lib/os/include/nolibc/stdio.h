/* --- The Kairo Project -------------------------- nolibc/stdio.h --- *
 *
 *   The C library's stdio on a target whose os layer stands in for one:
 *   the FILE type and EOF only. There are no streams here; a call to a
 *   stdio function is a compile error (it is not declared).
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#pragma once

typedef struct os_nolibc_file FILE;

#define EOF (-1)
