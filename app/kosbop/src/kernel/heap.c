//#include <assert.h>

#include "heap.h"
#include "arch/csr.h"

static block_t *first_block;

void _init_heap(size_t heap_size, void* heap_start) {
    first_block = heap_start;
    first_block->_size = (heap_size - sizeof(block_t)) >> 2;
    first_block->free = true;
    first_block->last = true;
}

void* allocate_block(block_t* blk, size_t size) {
    // Precondition: blk is free and BLOCK_SIZE(blk) >= size and size is a multiple of 4
    if (BLOCK_SIZE(blk) <= size + sizeof(block_t) + sizeof(max_align_t)) {
        // We can't allocate a new header and the smallest amount of data, so we return blk
        blk->free = false;
        return blk + 1;
    }
   
    // The new block goes from the end of blk (with its size having been set) to the former end of blk (endpoint)
    uintptr_t endpoint = BLOCK_DATA(blk) + BLOCK_SIZE(blk);
    block_t* new_blk = (block_t*)(BLOCK_DATA(blk) + size);
    new_blk->_size = (endpoint - BLOCK_DATA(new_blk)) >> 2;
    new_blk->free = true;
    new_blk->last = blk->last;
   
    blk->_size = size >> 2;
    blk->free = false;
    blk->last = false;
    return blk + 1;
}

void consolidate(block_t* blk) {
    uintptr_t endpoint = BLOCK_DATA(blk) + BLOCK_SIZE(blk);
    while (!blk->last) {
        block_t* next = (block_t*)endpoint;
        if (!next->free) break;
        endpoint = BLOCK_DATA(next) + BLOCK_SIZE(next);
        blk->last = next->last;
    }
    blk->_size = (endpoint - BLOCK_DATA(blk)) >> 2;
}

void* heap_malloc(size_t size) {
    if (size == 0 || size > UINT32_MAX - 3) return NULL;
    uint32_t interrupts_enabled = save_and_disable_machine_interrupts();
    // simple greedy algorithm: selects the first available free block that fits the size
    // size = (size - 1) / sizeof(max_align_t) + 1;
    const size_t _s = sizeof(max_align_t) - 1;
    size = (size + _s) & ~_s;      // Corrects size for addressibility
    block_t* blk;
    block_t* nextblk = first_block;
    do {
        blk = nextblk;
        if (blk->free) consolidate(blk);     // We merge adjacent free blocks in malloc
        if (BLOCK_SIZE(blk) >= size && blk->free) {
            void* ret = allocate_block(blk, size);
            restore_machine_interrupts(interrupts_enabled);
            return ret;
        }
        nextblk = (block_t*)(BLOCK_DATA(blk) + BLOCK_SIZE(blk));
    } while (!BLOCK_LAST(blk));
    restore_machine_interrupts(interrupts_enabled);
    return NULL;
}

void heap_free(void* ptr) {
    if (!ptr) return;
    uint32_t interrupts_enabled = save_and_disable_machine_interrupts();
    block_t* blk = (block_t*)ptr - 1;
    blk->free = true;
    restore_machine_interrupts(interrupts_enabled);
}

#if !defined(ESP_PLATFORM)
void* malloc(size_t size) {
    return heap_malloc(size);
}

void free(void* ptr) {
    heap_free(ptr);
}
#endif
