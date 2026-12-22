/* HostROMPreflight.h: check a detached launch record before the single
   host preparation attempt. No machine objects or shared defaults exist here. */
#ifndef FUSE_COCOA_HOST_ROM_PREFLIGHT_H
#define FUSE_COCOA_HOST_ROM_PREFLIGHT_H

#include "HostROMProvider.h"

typedef struct {
  const char *missing_bank; /* Borrowed static bundle name, NULL if unknown */
  int used_48;
} cocoa_rom_preflight;

static inline int
cocoa_rom_available( cocoa_rom_provider *provider, const char *name )
{
  /* A failed check may be recovered by the caller's fallback policy. */
  cocoa_rom_provider probe = { .resources = provider->resources };
  fuse_host_rom rom;
  int error = cocoa_acquire_rom( &probe, name, &rom );
  if( rom.release ) rom.release( rom.context );
  return !error;
}

static inline int
cocoa_machine_roms_available( cocoa_rom_provider *provider, const settings_info *host,
                              const char **missing )
{
  const char *id = host->start_machine;
  size_t i;
  int found = 0;
  *missing = NULL;
  if( !id ) return 0;
  if( !strcmp( id, "48_ntsc" ) ) id = "48";
  for( i = 0; i < sizeof( cocoa_rom_bindings ) / sizeof( cocoa_rom_bindings[0] ); i++ ) {
    const cocoa_rom_binding *binding = &cocoa_rom_bindings[i];
    if( !binding->machine || strcmp( id, binding->machine ) ) continue;
    found = 1;
    const char *name = *(char *const *)( (const char *)host + binding->offset );
    if( !cocoa_rom_available( provider, name ) ) {
      *missing = binding->slot.bundled_name;
      return 0;
    }
  }
  return found;
}

/* Mirror machines/machines_periph.c before machine_init(). Inactive options
   for another model must survive. Only the launch copy is changed. */
static inline void
cocoa_check_optional_roms( cocoa_rom_provider *provider, settings_info *host,
                           NSMutableArray *disabled )
{
  const char *id = host->start_machine;
  int family48 = !strcmp( id, "16" ) || !strcmp( id, "48" ) ||
                 !strcmp( id, "48_ntsc" ) || !strcmp( id, "2048" );
  int family128 = !strcmp( id, "128" ) || !strcmp( id, "plus2" ) || !strcmp( id, "se" );

#define CHECK_BANK( option ) CHECK_ROM( option, host->rom_##option )
#define CHECK_ROM( option, path ) \
  do { \
    if( host->option && !cocoa_rom_available( provider, path ) ) { \
      host->option = 0; \
      [disabled addObject:@#option]; \
    } \
  } while( 0 )

  if( strcmp( id, "2048" ) ) CHECK_BANK( speccyboot );
  if( family48 || family128 ) {
    CHECK_BANK( beta128 );
    /* Peripheral slot zero is Interface 1 in both settings layouts. */
    CHECK_ROM( interface1, *settings_get_rom_setting( host, 0, 1 ) );
    CHECK_BANK( multiface128 );
    CHECK_BANK( opus );
    CHECK_BANK( plusd );
    CHECK_BANK( disciple );
    CHECK_BANK( usource );
  }
  if( family48 ) {
    CHECK_BANK( multiface1 );
    CHECK_BANK( ttx2000s );
    CHECK_BANK( didaktik80 );
    CHECK_BANK( uspeech );
  }
  if( !strcmp( id, "plus2a" ) || !strcmp( id, "plus3" ) || !strcmp( id, "plus3e" ) )
    CHECK_BANK( multiface3 );
#undef CHECK_ROM
#undef CHECK_BANK
}

/* On failure discard host without calling prepare. A saved machine with a
   missing bank can fall back only if the 48K bank is itself usable. */
static inline int
cocoa_preflight_host_roms( cocoa_rom_provider *provider, const settings_info *native,
                           int explicit_machine, settings_info *host,
                           cocoa_rom_preflight *report, NSMutableArray *disabled )
{
  *report = (cocoa_rom_preflight){ 0 };
  if( cocoa_copy_rom_settings( host, native, 1 ) ) return 1;
  if( !cocoa_machine_roms_available( provider, host, &report->missing_bank ) ) {
    const char *missing;
    if( explicit_machine || !report->missing_bank || !strcmp( host->start_machine, "48" ) )
      return 1;
    settings_set_string( &host->start_machine, "48" );
    if( !cocoa_machine_roms_available( provider, host, &missing ) ) {
      report->missing_bank = missing;
      return 1;
    }
    report->used_48 = 1;
  }
  cocoa_check_optional_roms( provider, host, disabled );
  return 0;
}

#endif
