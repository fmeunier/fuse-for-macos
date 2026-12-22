/* Compile the unmodified Fuse 1.10.2 settings implementation as C.
   Only the pinned pre-vendor fork uses the previous ROM field names. */
#include <config.h>

#include <settings.h>
#include <settings_cocoa.h>

#if COCOA_PINNED_SETTINGS

/* Only the upstream slot lookup hard-codes these eight upstream names. */
#define rom_16 rom_16_0
#define rom_48 rom_48_0
#define rom_tc2048 rom_2048_0
#define rom_tc2068_0 rom_2068_0
#define rom_tc2068_1 rom_2068_1
#define rom_spec_se_0 rom_se_0
#define rom_spec_se_1 rom_se_1
#define rom_interface_1 rom_interface1
#endif

/* 1.10.2 frees the destination before reading the source. Preserve Cocoa's
   self-copy guarantee at the boundary, not in the upstream generator. */
static void core_copy( settings_info *dest, settings_info *src );
static void core_replace( settings_info *dest, const settings_info *src );
#define settings_copy core_copy
#define settings_replace core_replace
#include <settings_core.inc>
#undef settings_replace
#undef settings_copy

void
settings_copy( settings_info *dest, settings_info *src )
{
  if( dest != src ) core_copy( dest, src );
}

void
settings_replace( settings_info *dest, const settings_info *src )
{
  if( dest != src ) core_replace( dest, src );
}
