// TODO: Add reset assertions for the DUT's input protocol.
    a_reset_mapping: assert property (
        rst |=> lookup_preg[0] == W'(lookup_areg[0])
    );
