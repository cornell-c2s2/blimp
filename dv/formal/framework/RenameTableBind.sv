bind RenameTable RenameTableProperties #(
    .N(p_num_phys_regs),
    .W(p_phys_addr_bits)
) rename_props (
    .clk         (clk),
    .rst         (rst),
    .alloc_areg  (alloc_areg),
    .alloc_en    (alloc_en),
    .alloc_rdy   (alloc_rdy),
    .lookup_areg (lookup_areg),
    .lookup_preg (lookup_preg),
    .free_list   (free_list)
);
