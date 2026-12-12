# Supplement the isolated upstream build without changing its sources or tests.
worker_objects = $(filter-out unittests/legacylifecycletest.o,$(unittests_legacyenginelinktest_OBJECTS))
.PHONY: check-worker-debugger
check-worker-debugger: unittests/legacyenginelinktest
	$(CC) $(DEFS) $(DEFAULT_INCLUDES) $(INCLUDES) $(AM_CPPFLAGS) $(CPPFLAGS) $(AM_CFLAGS) $(CFLAGS) -I"$(wrapper)/models" -c "$(wrapper)/tests/worker_debugger.c" -o worker_debugger.o
	$(CC) $(DEFS) $(DEFAULT_INCLUDES) $(INCLUDES) $(AM_CPPFLAGS) $(CPPFLAGS) -fblocks -I"$(wrapper)/models" -c "$(wrapper)/tests/worker_display.m" -o worker_display.o
	$(LINK) worker_debugger.o worker_display.o $(worker_objects) $(unittests_legacyenginelinktest_LDADD) $(LIBS) -framework Foundation
	@set -e; for mode in budget frame; do \
	  ./check-worker-debugger --lifecycle-test $$mode --machine 48 --rom-48 "$(srcdir)/roms/48.rom" --no-autosave-settings --no-sound; \
	done
