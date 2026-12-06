// Included inside RenameTableProperties for reset-only proofs.

    // reset correctness 
    generate 
        for(genvar i = 1; i < N; i++) begin
            a_reset_free_list: assert property (
                @(posedge clk) disable iff (1'b0)
                rst |=> free_list[i] == (i >= NUM_ARCH_REGS)
            );
        end
    endgenerate

    // mapping correctness
    generate
        for(genvar i = 0; i < 2; i++) begin
            a_reset_mapping: assert property (
                @(posedge clk) disable iff (1'b0)
                rst |=> lookup_preg[i] == W'(lookup_areg[i])
                && !lookup_pending[i]
            );
        end
    endgenerate
