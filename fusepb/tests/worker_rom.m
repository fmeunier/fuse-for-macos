/* Exercise the slot adapter with the app's generated settings record. */
#include <config.h>

#include <assert.h>

#include "HostROMPreflight.h"

static void
write_rom( const char *root, const char *name, size_t length, int value )
{
  char path[PATH_MAX];
  assert( !strchr( name, '/' ) );
  assert( snprintf( path, sizeof( path ), "%s/%s", root, name ) < sizeof( path ) );
  FILE *file = fopen( path, "wb" );
  assert( file );
  assert( fputc( value, file ) == value );
  assert( !fseek( file, length - 1, SEEK_SET ) );
  assert( fputc( value, file ) == value );
  assert( !fclose( file ) );
}

static void
probe_preflight( cocoa_rom_provider *provider )
{
  static const struct {
    const char *id;
    unsigned disabled;
  } machines[] = {
    { "16", 12 }, { "48", 12 }, { "48_ntsc", 12 }, { "2048", 11 },
    { "128", 8 }, { "plus2", 8 }, { "se", 8 },
    { "plus2a", 2 }, { "plus3", 2 }, { "plus3e", 2 },
    { "2068", 1 }, { "ts2068", 1 }, { "pentagon", 1 },
    { "pentagon512", 1 }, { "pentagon1024", 1 }, { "scorpion", 1 }
  };
  settings_info native = { 0 }, host = { 0 };
  cocoa_rom_preflight report;
  NSMutableArray *disabled = [NSMutableArray array];
  size_t i;
  settings_defaults( &native );
  native.speccyboot = native.interface1 = native.multiface1 = native.multiface128 = 1;
  native.multiface3 = native.beta128 = native.opus = native.plusd = native.disciple = 1;
  native.usource = native.ttx2000s = native.didaktik80 = native.uspeech = 1;
  /* Only provide machine banks. Beta shares trdos.rom with the Pentagons,
     so test it missing on the 48K family before creating that file. */
  for( i = 0; i < sizeof( machines ) / sizeof( machines[0] ); i++ ) {
    const char *id = machines[i].id;
    size_t j;
    for( j = 0; j < sizeof( cocoa_rom_bindings ) / sizeof( cocoa_rom_bindings[0] ); j++ ) {
      const cocoa_rom_binding *binding = &cocoa_rom_bindings[j];
      if( binding->machine && !strcmp( binding->machine, id ) )
        write_rom( provider->resources, binding->slot.bundled_name, binding->slot.length, 1 );
    }
    settings_set_string( &native.start_machine, id );
    [disabled removeAllObjects];
    assert( !cocoa_preflight_host_roms( provider, &native, 1, &host, &report, disabled ) );
    assert( !report.used_48 && !report.missing_bank && disabled.count == machines[i].disabled );
    assert( !strcmp( host.start_machine, id ) && native.interface1 && native.multiface3 );
    if( !strcmp( id, "plus3" ) ) assert( host.interface1 && !host.multiface3 );
    if( !strcmp( id, "2048" ) ) assert( host.speccyboot && !host.interface1 );
  }
  write_rom( provider->resources, "128-1.rom", 128, 0 );
  settings_set_string( &native.start_machine, "128" );
  [disabled removeAllObjects];
  assert( cocoa_preflight_host_roms( provider, &native, 1, &host, &report, disabled ) );
  assert( !report.used_48 && !strcmp( report.missing_bank, "128-1.rom" ) && !disabled.count );
  settings_set_string( settings_get_rom_setting( &native, 0, 1 ), "128-0.rom" );
  assert( !cocoa_preflight_host_roms( provider, &native, 0, &host, &report, disabled ) );
  assert( report.used_48 && host.interface1 && !host.multiface1 && host.multiface3 );
  assert( !strcmp( native.start_machine, "128" ) && !strcmp( host.start_machine, "48" ) );
  write_rom( provider->resources, "48.rom", 128, 0 );
  assert( cocoa_preflight_host_roms( provider, &native, 0, &host, &report, nil ) );
  assert( !report.used_48 && !strcmp( report.missing_bank, "48.rom" ) );
  settings_free( &native );
  settings_free( &host );
}

void
probe_worker_rom( void )
{
  settings_info native = { 0 }, host = { 0 }, restored = { 0 };
  char root[PATH_MAX];
  char directory[] = "rom-probe-XXXXXX";
  assert( mkdtemp( directory ) );
  cocoa_rom_provider provider = { realpath( directory, root ) };
  fuse_host_resources resources = { &provider, cocoa_acquire_rom };
  fuse_host_rom rom;
  size_t i, count = sizeof( cocoa_rom_bindings ) / sizeof( cocoa_rom_bindings[0] );
  assert( provider.resources && count == 53 );
  probe_preflight( &provider );
  settings_defaults( &native );
  assert( !cocoa_copy_rom_settings( &host, &native, 1 ) );
  assert( !strcmp( host.rom_sp0256, native.rom_sp0256 ) );
  assert( !cocoa_copy_rom_settings( &restored, &host, 0 ) );
  assert( settings_equal( &native, &restored ) );
  for( i = 0; i < count; i++ ) {
    const cocoa_rom_binding *binding = &cocoa_rom_bindings[i];
    const char *logical = *(char **)( (char *)&host + binding->offset );
    const char *name = *(char **)( (char *)&native + binding->offset );
    assert( !strcmp( name, binding->slot.bundled_name ) );
    write_rom( root, name, binding->slot.length, 1 );
    assert( !resources.acquire_rom( resources.context, logical, &rom ) );
    assert( !rom.custom && rom.length == binding->slot.length && rom.data[0] == 1 );
    rom.release( rom.context );
  }

  /* Shared bad override, different fallback bytes. A name that looks like
     an internal request must survive a native -> host -> native round trip. */
  write_rom( root, "128-0.rom", 16384, 2 );
  write_rom( root, "128-1.rom", 16384, 3 );
  settings_set_string( &native.rom_128_0, "missing.rom" );
  settings_set_string( &native.rom_128_1, "missing.rom" );
  settings_set_string( settings_get_rom_setting( &native, 1, 0 ), "rom_48_0:mine.rom" );
  settings_set_string( settings_get_rom_setting( &native, 0, 1 ), "128-0.rom" );
  assert( !cocoa_copy_rom_settings( &host, &native, 1 ) );
  assert( !cocoa_copy_rom_settings( &restored, &host, 0 ) );
  assert( settings_equal( &native, &restored ) );
  assert( [cocoa_preference_values( &restored ) isEqual:cocoa_preference_values( &native )] );
  assert( !resources.acquire_rom( resources.context, host.rom_128_0, &rom ) );
  assert( !rom.custom && rom.data[0] == 2 );
  rom.release( rom.context );
  assert( !resources.acquire_rom( resources.context, host.rom_128_1, &rom ) );
  assert( !rom.custom && rom.data[0] == 3 );
  rom.release( rom.context );
  assert( !resources.acquire_rom( resources.context, *settings_get_rom_setting( &host, 0, 1 ), &rom ) );
  assert( rom.custom && rom.length == 16384 && rom.data[0] == 2 );
  rom.release( rom.context );
  assert( resources.acquire_rom( resources.context, "128-0.rom", &rom ) );
  assert( !rom.data && !rom.release );
  assert( cocoa_copy_rom_settings( &restored, &native, 0 ) );
  settings_free( &native );
  settings_free( &host );
  settings_free( &restored );
}
