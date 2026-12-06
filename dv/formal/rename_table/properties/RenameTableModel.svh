// Included inside RenameTableProperties.

    // Check allocations readiness 
    logic any_free;
    always_comb begin 
        any_free = '0;
        for(int i = 1; i < N; i++) begin
            any_free |= free_list[i]; 
        end
    end

    // Reference model for mapping and completion.
    // -----------------------------------------------------------------------

    logic [W-1:0] ref_map [NUM_ARCH_REGS];
    logic         ref_pending [NUM_ARCH_REGS];

    always_ff @(posedge clk) begin
        if(rst) begin
            for(int i = 0; i < NUM_ARCH_REGS; i++) begin
                ref_map[i] <= W'(i);
                ref_pending[i] <= 1'b0;
            end
        end else begin 
            for(int i = 1; i < NUM_ARCH_REGS; i++) begin
                if(complete_val && complete_preg == ref_map[i]) begin
                    ref_pending[i] <= 1'b0;
                end
            end

            if(alloc_xfer && alloc_areg != 0) begin
                ref_map[alloc_areg] <= alloc_preg;
                ref_pending[alloc_areg] <= 1'b1;
            end
        end
    end

    // free list reference model
    logic ref_free [N-1:1];
    always_ff @(posedge clk) begin
        if(rst) begin
            for(int i = 1; i < N; i++) begin
                ref_free[i] <= (i >= NUM_ARCH_REGS);
            end
        end 
        else begin
            if(free_val && free_ppreg > 0 && free_ppreg < N) begin
                ref_free[free_ppreg] <= 1'b1;
            end
            if(alloc_xfer && alloc_areg != 0 && alloc_preg > 0 && alloc_preg < N) begin
                ref_free[alloc_preg] <= 1'b0;
            end
        end
    end

    // free count check 
    logic [W-1:0] free_count;
    always_comb begin
        free_count = '0;
        for(int i = 1; i < N; i++) begin
            free_count += free_list[i];
        end
    end
