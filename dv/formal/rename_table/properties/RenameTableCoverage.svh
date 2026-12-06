// Included inside RenameTableProperties.

    c_first_alloc: cover property (
        alloc_xfer && alloc_areg != 0
    );

    // sucessful allocation of all architectural registers.
    c_all_alloc: cover property (
        alloc_xfer && alloc_areg != 0
    );

    // free list is empty
    c_free_list_empty: cover property (
        !alloc_rdy
    );

    // Recovery after exhaustion 
    c_recovery: cover property (
        (!alloc_rdy && free_val && free_ppreg > 0 && free_ppreg < N)
        ##1 alloc_rdy
    );

    // back-to-back renames of the same architectural register.
    generate
        for(genvar i = 1; i < NUM_ARCH_REGS; i++) begin
            c_back_to_back: cover property (
                (alloc_xfer && alloc_areg == i) 
                ##1
                (alloc_xfer && alloc_areg == i)
            );
        end
    endgenerate

    // simultaneous allocation, completion, and commit
    c_concurrent: cover property (
        alloc_xfer && alloc_areg != 0 && complete_val && free_val
    );

    // complete bypass
    c_complete_bypass: cover property (
        lookup_en[0] && lookup_areg[0] != 0 && ref_pending[lookup_areg[0]]
        && complete_val && complete_preg == lookup_preg[0]
        && !lookup_pending[0]
    );

    // allocation wins over completion
    c_alloc_wins: cover property (
        alloc_xfer && alloc_areg != 0 && 
        complete_val && complete_preg == ref_map[alloc_areg]
    );

    generate 
        for(genvar i = 1; i <= N - 32; i++) begin
            c_free_count: cover property (
                free_count == i
            );
        end
    endgenerate

    // Cross coverage of allocation, completion, and commit
    wire A = alloc_xfer && alloc_areg != 0;
    wire C = complete_val;
    wire F = free_val && free_ppreg != 0;

    generate
        for (genvar k = 0; k < 8; k++) begin : OP_CROSS

            c_operation_cross: cover property (
                {A, C, F} == 3'(k)
            );

        end
    endgenerate

    // Every architectural register is allocated at least once
    generate
    for (genvar a = 1; a < 32; a++) begin : AREG_COV

        c_rename_areg: cover property (
            alloc_xfer && alloc_areg == a
        );

    end

    // Every physical register is allocated at least once
    for (genvar r = 1; r < N; r++) begin : PREG_COV

        c_allocate_preg: cover property (
            alloc_xfer && alloc_areg != 0 &&
            alloc_preg == r
        );

    end
    endgenerate
