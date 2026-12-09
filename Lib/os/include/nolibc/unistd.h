/* --- The Kairo Project ------------------------- nolibc/unistd.h --- *
 *
 *   POSIX's unistd.h on a target whose os layer stands in for the C
 *   library. There is no process, file descriptor or file system API here,
 *   so it declares nothing: a call to one of its functions is a compile
 *   error.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#pragma once

#include <stddef.h>
