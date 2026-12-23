UPSTREAM_ROOT ?= deps/fuse
PERL_ROOT = $(UPSTREAM_ROOT)/perl
UI_ROOT = $(UPSTREAM_ROOT)/ui
Z80_ROOT = $(UPSTREAM_ROOT)/z80

.PHONY: all core-generated options-generated settings-generated
all: core-generated options-generated settings-generated

# Xcode owns these outputs. Tests supply an isolated temporary directory.
ifeq ($(strip $(CORE_GEN_DIR)),)
core-generated options-generated settings-generated:
	$(error CORE_GEN_DIR is required; build the Fuse scheme or run make fuse from the repository root)
else
# Escape spaces in make target names, not in the shell's quoted paths.
empty :=
space := $(empty) $(empty)
GEN_PATH = $(subst $(space),\$(space),$(CORE_GEN_DIR))
Z80_DIR = $(GEN_PATH)/z80
DEBUGGER_DIR = $(GEN_PATH)/debugger
Z80_FILES = opcodes_base.c z80_cb.c z80_ddfd.c z80_ddfdcb.c z80_ed.c
Z80_OUTPUTS = $(addprefix $(Z80_DIR)/,$(Z80_FILES))
DEBUGGER_OUTPUTS = $(addprefix $(DEBUGGER_DIR)/,commandl.c commandy.c commandy.h commandy.tab.h)

core-generated: $(Z80_OUTPUTS) $(DEBUGGER_OUTPUTS)

$(GEN_PATH) $(Z80_DIR) $(DEBUGGER_DIR):
	mkdir -p "$@"

SETTINGS_OUTPUTS = $(addprefix $(GEN_PATH)/,settings.h settings_core.inc settings.m settings_cocoa.h)
settings-generated: $(SETTINGS_OUTPUTS)

$(SETTINGS_OUTPUTS): Makefile CocoaSettings.pm settings-cocoa.pl $(UPSTREAM_ROOT)/settings.dat $(PERL_ROOT)/Fuse.pm | $(GEN_PATH)
$(GEN_PATH)/settings.h: $(UPSTREAM_ROOT)/settings-header.pl
	(cd $(UPSTREAM_ROOT) && perl "$(CURDIR)/settings-cocoa.pl" --header settings.dat) > "$@.tmp" && mv "$@.tmp" "$@"

$(GEN_PATH)/settings_core.inc: $(UPSTREAM_ROOT)/settings.pl $(UI_ROOT)/options.dat
	(cd $(UPSTREAM_ROOT) && perl "$(CURDIR)/settings-cocoa.pl" --core settings.dat ui/options.dat) > "$@.tmp" && mv "$@.tmp" "$@"

$(GEN_PATH)/settings.m: settings-startup.pl settings-preferences.pl settings-cocoa-header.pl $(UI_ROOT)/options.dat
	(cd $(UPSTREAM_ROOT) && perl "$(CURDIR)/settings-cocoa.pl" --native settings.dat ui/options.dat) > "$@.tmp" && mv "$@.tmp" "$@"

$(GEN_PATH)/settings_cocoa.h: settings-cocoa-header.pl
	perl -I$(PERL_ROOT) settings-cocoa-header.pl $(UPSTREAM_ROOT)/settings.dat > "$@.tmp" && mv "$@.tmp" "$@"

OPTIONS_OUTPUTS = $(addprefix $(GEN_PATH)/,options.h options_cocoa.h options.m)
options-generated: $(OPTIONS_OUTPUTS)

$(GEN_PATH)/options.dat: $(PERL_ROOT)/cpp-perl.pl config.h $(UI_ROOT)/options.dat Makefile | $(GEN_PATH)
	perl $< config.h $(UI_ROOT)/options.dat > "$@.tmp" && mv "$@.tmp" "$@"

$(GEN_PATH)/options.h: options-header.pl
$(GEN_PATH)/options_cocoa.h: options-cocoa-header.pl
$(GEN_PATH)/options.m: options.pl
$(OPTIONS_OUTPUTS): $(GEN_PATH)/options.dat $(PERL_ROOT)/Fuse.pm $(PERL_ROOT)/Fuse/Dialog.pm Makefile
	perl -I$(PERL_ROOT) $(filter options%.pl,$^) - $(if $(filter %.h,$@),public) < "$(CORE_GEN_DIR)/options.dat" > "$@.tmp" && mv "$@.tmp" "$@"

$(Z80_DIR)/opcodes_base.c: $(Z80_ROOT)/opcodes_base.dat
$(Z80_DIR)/z80_cb.c: $(Z80_ROOT)/opcodes_cb.dat
$(Z80_DIR)/z80_ddfd.c: $(Z80_ROOT)/opcodes_ddfd.dat
$(Z80_DIR)/z80_ddfdcb.c: $(Z80_ROOT)/opcodes_ddfdcb.dat
$(Z80_DIR)/z80_ed.c: $(Z80_ROOT)/opcodes_ed.dat

$(Z80_OUTPUTS): Makefile $(Z80_ROOT)/z80.pl $(PERL_ROOT)/Fuse.pm | $(Z80_DIR)
	(cd $(Z80_ROOT) && perl -I../perl z80.pl $(notdir $(filter %.dat,$^))) > "$@.tmp" && mv "$@.tmp" "$@"

.DELETE_ON_ERROR:

# Apple's make 3.81 lacks grouped targets. Serialize the two outputs and
# regenerate the pair if only the header was removed.
PARSER = $(UPSTREAM_ROOT)/debugger/commandy.y
GENERATE_PARSER = bison -d -o "$(CORE_GEN_DIR)/debugger/commandy.c" "$(PARSER)"
$(DEBUGGER_DIR)/commandy.c: $(PARSER) Makefile | $(DEBUGGER_DIR)
	$(GENERATE_PARSER)

$(DEBUGGER_DIR)/commandy.h: | $(DEBUGGER_DIR)/commandy.c
	test -f "$@" || $(GENERATE_PARSER)

# The pinned lexer uses the Xcode spelling; the release uses debugger/commandy.h.
$(DEBUGGER_DIR)/commandy.tab.h: $(DEBUGGER_DIR)/commandy.h
	ln -sf commandy.h "$@"

$(DEBUGGER_DIR)/commandl.c: $(UPSTREAM_ROOT)/debugger/commandl.l Makefile | $(DEBUGGER_DIR)
	flex -o "$@" "$<"
endif
