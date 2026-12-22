/* HostLaunchFiles.h: merge untyped launch paths on the worker after READY. */
#ifndef FUSE_COCOA_HOST_LAUNCH_FILES_H
#define FUSE_COCOA_HOST_LAUNCH_FILES_H

#include "HostStartupActions.h"
#include "machine.h"
#include "periph.h"
#include "utils.h"

/* Generic Open must not apply the dedicated screen panel's default-to-SCR
   policy to unrecognized documents. */
static inline int
cocoa_screen_format( libspectrum_id_t type, fuse_screenshot_format *format )
{
  switch( type ) {
  case LIBSPECTRUM_ID_SCREEN_SCR: *format = FUSE_SCREENSHOT_SCR; return 1;
  case LIBSPECTRUM_ID_SCREEN_MLT: *format = FUSE_SCREENSHOT_MLT; return 1;
  default: return 0;
  }
}

/* Only classify inputs with an unambiguous destination here. A controller
   choice or an unsupported class must go back to the caller, not disappear. */
static inline cocoa_startup_kind
cocoa_startup_destination( const cocoa_startup_actions *actions,
                           libspectrum_class_t type )
{
  switch( type ) {
  case LIBSPECTRUM_CLASS_SNAPSHOT: return COCOA_START_SNAPSHOT;
  case LIBSPECTRUM_CLASS_SCREENSHOT: return COCOA_START_SCREEN;
  case LIBSPECTRUM_CLASS_RECORDING: return COCOA_START_PLAYBACK;
  case LIBSPECTRUM_CLASS_TAPE: return COCOA_START_TAPE;
  case LIBSPECTRUM_CLASS_DISK_GENERIC:
    /* Match startup priority, not ordinary Open's narrower fallback. */
    if( machine_current->capabilities & LIBSPECTRUM_MACHINE_CAPABILITY_PLUS3_DISK )
      return COCOA_START_PLUS3;
    if( machine_current->capabilities & LIBSPECTRUM_MACHINE_CAPABILITY_TRDOS_DISK )
      return COCOA_START_BETA;
    if( periph_is_active( PERIPH_TYPE_BETA128 ) ) return COCOA_START_BETA;
    if( periph_is_active( PERIPH_TYPE_PLUSD ) ) return COCOA_START_PLUSD;
    if( periph_is_active( PERIPH_TYPE_DIDAKTIK80 ) ) return COCOA_START_DIDAKTIK;
    if( periph_is_active( PERIPH_TYPE_DISCIPLE ) ) return COCOA_START_DISCIPLE;
    if( periph_is_active( PERIPH_TYPE_OPUS ) ) return COCOA_START_OPUS;
    break;
  case LIBSPECTRUM_CLASS_DISK_PLUS3: return COCOA_START_PLUS3;
  case LIBSPECTRUM_CLASS_DISK_TRDOS: return COCOA_START_BETA;
  case LIBSPECTRUM_CLASS_DISK_OPUS: return COCOA_START_OPUS;
  case LIBSPECTRUM_CLASS_DISK_DIDAKTIK: return COCOA_START_DIDAKTIK;
  case LIBSPECTRUM_CLASS_DISK_PLUSD:
    return periph_is_active( PERIPH_TYPE_DISCIPLE ) ? COCOA_START_DISCIPLE : COCOA_START_PLUSD;
  case LIBSPECTRUM_CLASS_CARTRIDGE_TIMEX: return COCOA_START_DOCK;
  case LIBSPECTRUM_CLASS_CARTRIDGE_IF2: return COCOA_START_IF2;
  case LIBSPECTRUM_CLASS_MICRODRIVE:
    for( int slot = COCOA_START_MDR1; slot <= COCOA_START_MDR8; slot++ ) {
      if( !actions->argument[slot] ) return (cocoa_startup_kind)slot;
    }
    break;
  case LIBSPECTRUM_CLASS_HARDDISK:
    /* Preserve launch priority. Defer automatic ZXCF activation to Open. */
    if( periph_is_active( PERIPH_TYPE_ZXCF ) ) return COCOA_START_ZXCF;
    if( periph_is_active( PERIPH_TYPE_ZXATASP ) ) return COCOA_START_ZXATASP_MASTER;
    if( periph_is_active( PERIPH_TYPE_SIMPLEIDE ) ) return COCOA_START_SIMPLEIDE_MASTER;
    if( periph_is_active( PERIPH_TYPE_DIVIDE ) ) return COCOA_START_DIVIDE_MASTER;
    if( periph_is_active( PERIPH_TYPE_DIVMMC ) ) return COCOA_START_DIVMMC;
    if( periph_is_active( PERIPH_TYPE_ZXMMC ) ) return COCOA_START_ZXMMC;
    break;
  default: break;
  }
  return COCOA_START_COUNT;
}

/* The caller retains the path on refusal. Once dispatch begins, later Finder
   events belong to normal Open, even when the current action is parked. */
static inline fuse_host_operation_result
cocoa_stage_launch_file( cocoa_startup_actions *actions, const char *path )
{
  utils_file file;
  cocoa_startup_kind kind;
  if( actions->active || actions->cursor || actions->error ) return FUSE_HOST_OPERATION_BUSY;
  if( !path || !*path ) return FUSE_HOST_OPERATION_INVALID_ARGUMENT;
  utils_file_init( &file, path );
  if( utils_file_identify( &file ) ) {
    utils_file_free( &file );
    return FUSE_HOST_OPERATION_MEDIA_ERROR;
  }
  kind = cocoa_startup_destination( actions, file.file_class );
  if( kind == COCOA_START_SCREEN && !cocoa_screen_format( file.type, &actions->screen_format ) )
    kind = COCOA_START_COUNT;
  if( file.file_class == LIBSPECTRUM_CLASS_HARDDISK && kind == COCOA_START_COUNT ) {
    kind = COCOA_START_ZXCF;
    actions->automatic_zxcf = 1;
  }
  utils_file_free( &file );
  if( kind == COCOA_START_COUNT ) return FUSE_HOST_OPERATION_INVALID_ARGUMENT;
  settings_set_string( &actions->argument[kind], path );
  cocoa_startup_conflicts( actions );
  return FUSE_HOST_OPERATION_OK;
}

#endif
