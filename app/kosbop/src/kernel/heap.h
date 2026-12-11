#pragma once
#include "stdlib.h"
#include "types.h"

typedef union {
    struct {
        // _size is the size of _block not including the header!
        uint32_t _size : 30;     // true size is _size * 4
        uint32_t free : 1;
        uint32_t last : 1;
    };
    max_align_t __force_alignment;
} block_t;

static_assert(sizeof(block_t) % alignof(max_align_t) == 0);
static_assert(alignof(block_t) % 4 == 0);    // To guarantee that the last two bits of the size are always unused

#define BLOCK_SIZE(b) (size_t)((b)->_size << 2)
#define BLOCK_DATA(b) ((uintptr_t)((b) + 1))
#define BLOCK_LAST(b) ((b)->last)

void _init_heap(size_t heap_size, void* heap_start);
void* heap_malloc(size_t size);
void heap_free(void* ptr);
