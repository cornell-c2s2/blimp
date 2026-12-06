// Included inside RenameTableProperties.

    // x0 allocations should always be 0.
    a_x0_alloc: assert property (
        alloc_areg == 0 |-> alloc_preg == 0 && alloc_ppreg == 0
    );

    // x0 lookups should always be 0.
    generate
        for (genvar i = 0; i < 2; i++) begin : gen_lookup_asserts
            a_x0_lookup: assert property (
                lookup_en[i] && (lookup_areg[i] == 0)|-> lookup_preg[i] == 0 
                && !lookup_pending[i]
            );
        end
    endgenerate

    // Allocations in legal range and free physical registers.
    a_alloc_range:assert property (
        alloc_xfer && alloc_areg != 0 |-> alloc_preg > 0 
        && alloc_preg < N 
        && free_list[alloc_preg]
    );

    // Allocated registers is removed from free list.
    generate
        for (genvar i = 1; i < N; i++) begin
            a_alloc_free_list: assert property (
                alloc_xfer && alloc_preg == i |=> !free_list[i]
            );
        end
    endgenerate

    // Committed registers are added back to free list.
    generate 
        for(genvar i = 1; i < N; i++) begin
            a_commit_free_list: assert property (
                (free_val && free_ppreg == i) &&
                !(alloc_xfer && alloc_preg == i) |=> free_list[i]
            );
        end
    endgenerate

    a_alloc_rdy: assert property (
        alloc_en |-> alloc_rdy == any_free
    );

    // check previous mapping 
    a_previous_mapping: assert property (
        alloc_ppreg == ref_map[alloc_areg]
    );

    // check correct register loopup 
    generate
        for(genvar i = 0; i < 2; i++) begin: MAP_cHECK
            a_lookup_map: assert property (
                lookup_preg[i] == ref_map[lookup_areg[i]]
            ); 
        end
    endgenerate

    // check pending and completion bypass
    generate 
        for(genvar i = 0; i < 2; i++) begin: PENDING_CHECK
            a_lookup_pending: assert property (
                lookup_pending[i] == (lookup_areg[i] != 0 
                && ref_pending[lookup_areg[i]] 
                && !(complete_val && complete_preg == ref_map[lookup_areg[i]]))
            );
        end
    endgenerate

    // no physical register is shared between two architectural registers at the same time.
    generate 
        for(genvar i = 1; i < NUM_ARCH_REGS; i++) begin
            for(genvar j = i + 1; j < NUM_ARCH_REGS; j++) begin
                a_no_shared_mapping: assert property (
                    ref_map[i] != ref_map[j]
                );
            end
        end
    endgenerate

    // free list unchanged without allocation or commit.
    generate 
        for(genvar i = 1; i < N; i++) begin
            a_free_list_unchanged: assert property (
                !(alloc_xfer && alloc_preg == i) && 
                !(free_val && free_ppreg == i) |=>
                $stable(free_list[i])
            );
        end
    endgenerate

    // test free list model
    generate 
        for(genvar i = 1; i < N; i++) begin
            a_free_list_model: assert property (
                free_list[i] == ref_free[i]
            );
        end
    endgenerate

    // alloc a free physical register
    a_alloc_free: assert property (
        alloc_xfer && alloc_areg != 0 |-> free_list[alloc_preg]
    );

    // priority encoder
    generate 
        // Only registers below the largest legal allocation can be skipped.
        for(genvar i = 1; i < N - 1; i++) begin
            a_alloc_priority: assert property (
                alloc_xfer && alloc_areg != 0 && alloc_preg > i |->
                !ref_free[i]
            );
        end
    endgenerate

    generate 
        for(genvar i = 1; i < NUM_ARCH_REGS; i++) begin
            a_mapped_not_free: assert property (
                ref_map[i] > 0 &&
                ref_map[i] < N && !free_list[ref_map[i]]
            );
        end
    endgenerate

    // a_free_limit: assert property (
    //     free_count <= N - NUM_ARCH_REGS
    // );
