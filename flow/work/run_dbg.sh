export PATH=/OpenROAD-flow-scripts/tools/install/OpenROAD/bin:/OpenROAD-flow-scripts/tools/install/yosys/bin:/opt/orfs-python/bin:$PATH
make DESIGN_CONFIG=/work/flow/test/config.mk PLATFORM=asap5 PLATFORM_DIR=/work/flow/platforms/asap5 DESIGN_HOME=/work/flow WORK_HOME=/work/flow/work OPENROAD_EXE=/work/flow/work/openroad_dbg.sh cts 2>&1 | tail -30
