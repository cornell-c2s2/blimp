
bind RenameTable RenameTableProperties #(
    .N(p_num_phys_regs),
    .W(p_phys_addr_bits)
) rename_props (
    .clk            (clk),
    .rst            (rst),

    .alloc_areg     (alloc_areg),
    .alloc_preg     (alloc_preg),
    .alloc_ppreg    (alloc_ppreg),
    .alloc_en       (alloc_en),
    .alloc_rdy      (alloc_rdy),

    .lookup_areg    (lookup_areg),
    .lookup_preg    (lookup_preg),
    .lookup_pending (lookup_pending),
    .lookup_en      (lookup_en),

    .complete_val   (complete_val),
    .complete_preg  (complete_preg),

    .free_val       (free_val),
    .free_ppreg     (free_ppreg),

    .free_list      (free_list)
);
