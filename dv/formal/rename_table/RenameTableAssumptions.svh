// Included inside RenameTableProperties.

    generate 
        for(genvar i = 1; i < NUM_ARCH_REGS; i++) begin
            a_no_free_current: assume property (
                free_val && free_ppreg != 0 |-> 
                free_ppreg != ref_map[i]
            );
        end
    endgenerate
