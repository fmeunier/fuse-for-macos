/* HostROMProvider.h: translate between Cocoa ROM paths and host requests. */
#ifndef FUSE_COCOA_HOST_ROM_PROVIDER_H
#define FUSE_COCOA_HOST_ROM_PROVIDER_H

#include <stddef.h>

#include "HostROM.h"
#include "settings_cocoa.h"

typedef struct {
  const char *prefix;
  size_t offset;
  cocoa_rom_slot slot;
  const char *machine; /* NULL for peripheral banks */
} cocoa_rom_binding;

#define COCOA_ROM_BINDING( field, name, length, alternate, machine ) \
  { #field ":", offsetof( settings_info, field ), { name, length, alternate }, machine },
static const cocoa_rom_binding cocoa_rom_bindings[] = {
  COCOA_HOST_ROM_SLOTS( COCOA_ROM_BINDING )
};
#undef COCOA_ROM_BINDING

/* The provider borrows this directory through shutdown. No live settings
   lookup: the requested name carries both slot identity and the path from
   the exact record being applied, including during machine selection. */
typedef struct {
  const char *resources;
  fuse_host_diagnostic_fn notify;
  void *context;
} cocoa_rom_provider;

static inline int
cocoa_acquire_rom( void *context, const char *logical_name, fuse_host_rom *rom )
{
  const cocoa_rom_provider *provider = context;
  size_t i;
  *rom = (fuse_host_rom){ 0 };
  if( !provider || !logical_name ) return 1;
  for( i = 0; i < sizeof( cocoa_rom_bindings ) / sizeof( cocoa_rom_bindings[0] ); i++ ) {
    const cocoa_rom_binding *binding = &cocoa_rom_bindings[i];
    size_t prefix = strlen( binding->prefix );
    if( !strncmp( logical_name, binding->prefix, prefix ) ) {
      int error = cocoa_resolve_rom( provider->resources, &binding->slot,
                                     logical_name + prefix, rom );
      /* The host only marks a resource failure; it does not report the
         missing bank. Do not expose internal logical names to the user. */
      if( error && provider->notify ) {
        char message[256];
        snprintf( message, sizeof( message ), "Could not load a valid ROM for %s.",
                  binding->slot.bundled_name );
        provider->notify( provider->context, FUSE_DIAGNOSTIC_ERROR, message );
      }
      return error;
    }
  }
  return 1;
}

/* Translate a detached copy only, once per boundary crossing. Never strip
   prefixes from user input: even a path starting with "rom_48_0:" is data.
   Discard the destination on failure. */
static inline int
cocoa_copy_rom_settings( settings_info *dest, const settings_info *source,
                         int to_host )
{
  size_t i;
  if( dest == source ) return 1;
  settings_replace( dest, source );
  for( i = 0; i < sizeof( cocoa_rom_bindings ) / sizeof( cocoa_rom_bindings[0] ); i++ ) {
    const cocoa_rom_binding *binding = &cocoa_rom_bindings[i];
    char **field = (char **)( (char *)dest + binding->offset );
    const char *path = *(char *const *)( (const char *)source + binding->offset );
    size_t prefix = strlen( binding->prefix );
    if( to_host ) {
      char *name;
      if( !path || !*path ) path = binding->slot.bundled_name;
      if( asprintf( &name, "%s%s", binding->prefix, path ) < 0 ) return 1;
      settings_set_string( field, name );
      free( name );
    } else {
      if( !path || strncmp( path, binding->prefix, prefix ) ) return 1;
      settings_set_string( field, path + prefix );
    }
  }
  return 0;
}

/* A runtime edit crosses the same boundary as startup and autosave. Decode
   before merging so unchanged slots are never prefixed a second time. */
static inline NSDictionary *
cocoa_host_preference_values( const settings_info *host )
{
  settings_info native = { 0 };
  NSDictionary *values = nil;
  if( !cocoa_copy_rom_settings( &native, host, 0 ) ) {
    if( cocoa_adapter.typist_disabled ) {
      native.auto_load = cocoa_adapter.requested_auto_load;
      settings_set_string( &native.phantom_typist_mode, "Disabled" );
    }
    values = cocoa_project_preferences( &native, &cocoa_adapter );
  }
  settings_free( &native );
  return values;
}

static inline int
cocoa_merge_host_values( settings_info *host, NSDictionary *edits )
{
  settings_info native = { 0 };
  int error = cocoa_copy_rom_settings( &native, host, 0 );
  if( !error ) {
    cocoa_merge_runtime_values( &native, edits );
    if( edits[@"phantomtypistmode"] || edits[@"autoload"] ) {
      cocoa_native_settings proposed = { 0 };
      if( cocoa_adapter.typist_disabled ) {
        if( !edits[@"autoload"] ) native.auto_load = cocoa_adapter.requested_auto_load;
        if( !edits[@"phantomtypistmode"] ) settings_set_string( &native.phantom_typist_mode, "Disabled" );
      }
      cocoa_prepare_typist( &native, &proposed );
    }
    error = cocoa_copy_rom_settings( host, &native, 1 );
  }
  settings_free( &native );
  return error;
}

#endif
