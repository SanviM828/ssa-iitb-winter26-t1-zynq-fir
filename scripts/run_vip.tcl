# Run from anywhere:  vivado -mode batch -source scripts/run_vip.tcl -log results/week3_driver_vip.log -nojournal
set root [file normalize [file join [file dirname [info script]] ..]]
set env(FIR_ROOT) $root
file mkdir $root/results $root/build
cd $root/build

create_project -force vip_sim ./vip_sim -part xc7z020clg400-1
add_files [glob $root/rtl/*.v]
add_files -fileset sim_1 $root/tb/tb_driver_vip.sv
create_ip -name axi_vip -vendor xilinx.com -library ip -module_name axi_vip_0
set_property -dict [list CONFIG.INTERFACE_MODE {MASTER} CONFIG.PROTOCOL {AXI4LITE} \
    CONFIG.ADDR_WIDTH {12} CONFIG.DATA_WIDTH {32}] [get_ips axi_vip_0]
generate_target all [get_ips axi_vip_0]

exec {*}[auto_execok xsc] $root/tb/dpi_test.c $root/sw/driver/fir_driver.c $root/sw/reference/fir_ref.c \
    --gcc_compile_options -I$root/sw/platform/xsim \
    --gcc_compile_options -I$root/sw/driver \
    --gcc_compile_options -I$root/sw/reference >@stdout

set_property top tb_driver_vip [get_filesets sim_1]
set_property -name {xsim.elaborate.xelab.more_options} \
    -value "-sv_root $root/build/xsim.dir/work/xsc -sv_lib dpi" -objects [get_filesets sim_1]
set_property -name {xsim.simulate.runtime} -value {0ns} -objects [get_filesets sim_1]
launch_simulation
run all
close_sim
