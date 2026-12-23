/* Compile the unmodified Fuse 1.10.2 settings implementation as C. */
#include <config.h>

#include <settings.h>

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
