// TODO: Add golden model for the DUT's input protocol.
    logic any_free;

    always_comb begin
        any_free = 1'b0;
        for (int p = 1; p < N; p++) begin
            any_free |= free_list[p];
        end
    end
