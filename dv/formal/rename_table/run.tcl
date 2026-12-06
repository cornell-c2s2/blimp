clear -all

# Locate repository root.
set script_dir [file dirname [file normalize [info script]]]
set root [file normalize "$script_dir/../../.."]
set reset_only [expr {[info exists check_reset] && $check_reset}]
set defines [list +define+SYNTHESIS]
if {$reset_only} {
    lappend defines +define+RENAME_TABLE_RESET_ONLY
}

# Compile the RTL and verification files.
analyze -sv12 \
    {*}$defines \
    +incdir+$root \
    +incdir+$script_dir/properties \
    $root/hw/decode_issue/RenameTable.v \
    $script_dir/RenameTableProperties.sv \
    $script_dir/RenameTableBind.sv

# Elaborate DUT and bound checker.
elaborate -top RenameTable

# Use a separate project with -define check_reset 1 to verify reset behavior.
clock clk
set_prove_time_limit 2m
if {$reset_only} {
    reset -none
} else {
    reset -expression {rst}
}
prove -all
