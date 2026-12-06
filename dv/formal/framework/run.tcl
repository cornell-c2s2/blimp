# TODO: Set these in the Jasper console or uncomment and replace the examples.
# set rtl_name YourTopModule
# set rtl_file path/to/YourTopModule.sv
# Use a repository-relative path or an absolute path for rtl_file.

if {![info exists rtl_name] || ![info exists rtl_file]} {
    error "Set rtl_name and rtl_file before sourcing run.tcl"
}

set script_dir [file dirname [file normalize [info script]]]
set root [file normalize "$script_dir/../../.."]
set properties_dir [file join $script_dir properties]

# TODO: Adjust these if the DUT uses a different clock or reset expression.
set clock_signal clk
set reset_expression {rst}

# TODO: Name the checker and bind files after rtl_name, or update these paths.
set sources [list \
    [file join $root $rtl_file] \
    [file join $script_dir "${rtl_name}Properties.sv"] \
    [file join $script_dir "${rtl_name}Bind.sv"]]
foreach source_file $sources {
    if {![file isfile $source_file]} {
        error "Source file not found: $source_file"
    }
}

set reset_only [expr {[info exists check_reset] && $check_reset}]
set defines [list +define+SYNTHESIS]
if {$reset_only} {
    lappend defines +define+FORMAL_RESET_ONLY
}

clear -all
analyze -sv12 {*}$defines +incdir+$root +incdir+$properties_dir {*}$sources
elaborate -top $rtl_name

clock $clock_signal
set_prove_time_limit 2m
if {$reset_only} {
    reset -none
} else {
    reset -expression $reset_expression
}
prove -all
