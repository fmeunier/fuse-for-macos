/* Worker-side Cocoa policy around bulk host preparation and teardown. */
#ifndef FUSE_COCOA_HOST_LIFECYCLE_H
#define FUSE_COCOA_HOST_LIFECYCLE_H

#include "fuse.h"
#include "fuse-host-settings.h"
#include "ui/ui.h"
#include "HostDiagnostics.h"
#include "HostROMProvider.h"

/* The resource directory and inbox are both borrowed by the provider. */
static inline cocoa_rom_provider
cocoa_host_rom_provider( const char *resources, NSMutableArray *inbox )
{
  return (cocoa_rom_provider){ resources, cocoa_copy_host_diagnostic, (__bridge void *)inbox };
}

/* The caller owns both callback contexts until shutdown has returned. The
   bulk host does not call the Cocoa ui_init() that advertises mouse input. */
static inline fuse_init_result
cocoa_prepare_host( const settings_info *host, const fuse_host_resources *resources,
                    NSMutableArray *inbox )
{
  ui_mouse_present = 1;
  fuse_init_result result = cocoa_prepare_settings_with_diagnostics(
    host, resources, cocoa_copy_host_diagnostic, (__bridge void *)inbox );
  if( result != FUSE_INIT_READY ) {
    ui_mouse_present = 0;
    /* Keep a last-resort message for silent preparation failures only. */
    if( result == FUSE_INIT_FAILED ) {
      for( NSDictionary *entry in inbox ) {
        if( [entry[@"level"] intValue] == FUSE_DIAGNOSTIC_ERROR ) return result;
      }
      cocoa_copy_host_diagnostic( (__bridge void *)inbox, FUSE_DIAGNOSTIC_ERROR,
                                  "Could not initialize the emulator." );
    }
  }
  return result;
}

/* Capture while READY, before requesting exit. Once exiting, even a settings
   copy is rejected. No raw host strings or callback contexts cross to AppKit. */
static inline fuse_host_operation_result
cocoa_copy_exit_preferences( NSDictionary **values )
{
  settings_info *host;
  *values = nil;
  fuse_host_operation_result result = fuse_host_copy_settings( &host );
  if( result != FUSE_HOST_OPERATION_OK ) return result;
  if( host->autosave_settings ) {
    *values = cocoa_host_preference_values( host );
    if( !*values ) result = FUSE_HOST_OPERATION_INVALID_ARGUMENT;
  }
  fuse_host_free_settings( host );
  return result;
}

/* Queue this before the worker enqueues emulatorDidFinish. Even diagnostics
   issued during cleanup must reach AppKit before termination. */
static inline void
cocoa_shutdown_host( NSMutableArray *inbox, NSDictionary *values,
                     void (^receive)( NSArray * ) )
{
  fuse_shutdown();
  ui_mouse_present = 0;
  if( values ) {
    dispatch_async( dispatch_get_main_queue(), ^{
      NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
      for( NSString *key in values ) [defaults setObject:values[key] forKey:key];
    });
  }
  cocoa_deliver_host_diagnostics( inbox, receive );
}

#endif
