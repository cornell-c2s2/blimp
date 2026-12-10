# ========================================================================
# CMakeLists.txt
# ========================================================================
# Specifying the files to build the performance counter demo

set(APP_FILES
  topdown.cpp
  PARENT_SCOPE
)

set(SRC_FILES
  ../sqrt/sqrt-iter.c
  ../sqrt/sqrt-recur.c
  PARENT_SCOPE
)

# Reads hardware counters, so it only runs on the RTL simulators
set(APP_NO_NATIVE TRUE PARENT_SCOPE)
