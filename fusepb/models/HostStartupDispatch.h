/* Worker-only startup dispatch. Keep the action and its full question
   together until a matching answer has actually been consumed. */
#ifndef FUSE_COCOA_HOST_STARTUP_DISPATCH_H
#define FUSE_COCOA_HOST_STARTUP_DISPATCH_H

#include "HostStartupActions.h"
#include "WorkerDebugger.h"
#include "fuse-host-media.h"
#include "HostLaunchFiles.h"
#include "peripherals/ide/simpleide.h"
#include "peripherals/if1.h"

static inline fuse_host_operation_result
cocoa_startup_storage( const cocoa_startup_actions *actions, const char *path,
                       fuse_open_request *request )
{
  periph_type controller;
  libspectrum_ide_unit unit = LIBSPECTRUM_IDE_MASTER;
  fuse_host_operation_result result;
  switch( actions->cursor ) {
  case COCOA_START_SIMPLEIDE_MASTER: controller = PERIPH_TYPE_SIMPLEIDE; break;
  case COCOA_START_SIMPLEIDE_SLAVE: controller = PERIPH_TYPE_SIMPLEIDE; unit = LIBSPECTRUM_IDE_SLAVE; break;
  case COCOA_START_ZXATASP_MASTER: controller = PERIPH_TYPE_ZXATASP; break;
  case COCOA_START_ZXATASP_SLAVE: controller = PERIPH_TYPE_ZXATASP; unit = LIBSPECTRUM_IDE_SLAVE; break;
  case COCOA_START_ZXCF:
    if( actions->automatic_zxcf ) {
      /* Open chooses from configured flags, not active devices. Never let
         it redirect fallback to an unavailable or newly enabled device. */
      settings_info *current = NULL;
      int configured;
      result = fuse_host_copy_settings( &current );
      if( result != FUSE_HOST_OPERATION_OK ) return result;
      configured = current->zxcf_active || current->zxatasp_active || current->simpleide_active ||
                   current->divide_enabled || current->divmmc_enabled || current->zxmmc_enabled;
      fuse_host_free_settings( current );
      if( configured ) return FUSE_HOST_OPERATION_MEDIA_ERROR;
      return fuse_host_open_file( path, request );
    }
    controller = PERIPH_TYPE_ZXCF;
    break;
  case COCOA_START_DIVIDE_MASTER: controller = PERIPH_TYPE_DIVIDE; break;
  case COCOA_START_DIVIDE_SLAVE: controller = PERIPH_TYPE_DIVIDE; unit = LIBSPECTRUM_IDE_SLAVE; break;
  case COCOA_START_DIVMMC: controller = PERIPH_TYPE_DIVMMC; break;
  case COCOA_START_ZXMMC: controller = PERIPH_TYPE_ZXMMC; break;
  default: return FUSE_HOST_OPERATION_INVALID_ARGUMENT;
  }
  result = fuse_host_insert_mass_storage( controller, unit, path, &request->id );
  if( result == FUSE_HOST_OPERATION_NEEDS_DECISION ) {
    request->question = FUSE_OPEN_SAVE_MASS_STORAGE;
    request->detail.mass_storage.controller = controller;
    request->detail.mass_storage.unit = unit;
  } else if( result == FUSE_HOST_OPERATION_OK && controller == PERIPH_TYPE_SIMPLEIDE ) {
    /* do_start_files resets the IDE channel, not the Spectrum. */
    simpleide_reset( 0 );
  }
  return result;
}

/* Match the generic disk branches of utils_open_loaded_file(). */
static inline int
cocoa_generic_open_matches( int beta )
{
  switch( machine_current->machine ) {
  case LIBSPECTRUM_MACHINE_PLUS3:
  case LIBSPECTRUM_MACHINE_PLUS2A:
    return !beta;
  case LIBSPECTRUM_MACHINE_PENT:
  case LIBSPECTRUM_MACHINE_PENT512:
  case LIBSPECTRUM_MACHINE_PENT1024:
  case LIBSPECTRUM_MACHINE_SCORP:
    return beta;
  default:
    return beta && periph_is_active( PERIPH_TYPE_BETA128 );
  }
}

/* Only +3 and Beta have disk autoload hooks. Ordinary Open can silently
   skip a generic image, so use it only for machines it explicitly routes.
   A pending snapshot always requires insertion without autoload. */
static inline fuse_host_operation_result
cocoa_startup_boot_disk( const char *path, int beta, int snapshot, fuse_open_request *request )
{
  utils_file file;
  libspectrum_class_t type;
  fuse_host_operation_result result;
  utils_file_init( &file, path );
  if( utils_file_identify( &file ) ) {
    utils_file_free( &file );
    return FUSE_HOST_OPERATION_MEDIA_ERROR;
  }
  type = file.file_class;
  utils_file_free( &file );
  if( type != LIBSPECTRUM_CLASS_DISK_GENERIC &&
      type != ( beta ? LIBSPECTRUM_CLASS_DISK_TRDOS : LIBSPECTRUM_CLASS_DISK_PLUS3 ) )
    return FUSE_HOST_OPERATION_MEDIA_ERROR;
  if( beta ) {
    if( !( machine_current->capabilities & LIBSPECTRUM_MACHINE_CAPABILITY_TRDOS_DISK ) &&
        !periph_is_active( PERIPH_TYPE_BETA128 ) ) {
      result = fuse_host_select_machine( "scorpion" );
      if( result != FUSE_HOST_OPERATION_OK ) return result;
    }
  } else if( !( machine_current->capabilities & LIBSPECTRUM_MACHINE_CAPABILITY_PLUS3_DISK ) ) {
    result = fuse_host_select_machine( "plus3" );
    if( result != FUSE_HOST_OPERATION_OK ) return result;
  }
  if( !snapshot && ( type != LIBSPECTRUM_CLASS_DISK_GENERIC || cocoa_generic_open_matches( beta ) ) )
    return fuse_host_open_file( path, request );
  return fuse_host_insert_disk_file( beta ? FUSE_DISK_CONTROLLER_BETA : FUSE_DISK_CONTROLLER_PLUS3,
                                     0, path, request );
}

/* Explicit insertion does not select a machine. Keep an existing Dock-capable
   model (including TS2068), and check the input before leaving another model. */
static inline fuse_host_operation_result
cocoa_startup_dock( const char *path )
{
  fuse_cartridge_info *info = NULL;
  int available;
  fuse_host_operation_result result = fuse_host_copy_cartridge_info( FUSE_CARTRIDGE_TIMEX_DOCK, &info );
  if( result != FUSE_HOST_OPERATION_OK ) return result;
  available = info->available;
  fuse_cartridge_info_free( info );
  if( !available ) {
    utils_file file;
    int invalid;
    utils_file_init( &file, path );
    invalid = utils_file_identify( &file ) || file.file_class != LIBSPECTRUM_CLASS_CARTRIDGE_TIMEX;
    utils_file_free( &file );
    if( invalid ) return FUSE_HOST_OPERATION_MEDIA_ERROR;
    result = fuse_host_select_machine( "2068" );
    if( result != FUSE_HOST_OPERATION_OK ) return result;
  }
  return fuse_host_insert_cartridge( FUSE_CARTRIDGE_TIMEX_DOCK, path );
}

typedef struct {
  cocoa_startup_actions *actions;
  int embed_snapshot;
  fuse_open_request request;
} cocoa_startup_dispatch;

/* Legacy startup uses the numbered arguments for ordering, then inserts
   into the first empty drive. Never replace an occupied cartridge here. */
static inline fuse_host_operation_result
cocoa_startup_microdrive( const char *path )
{
  int slot;
  for( slot = 0; slot < 8; slot++ ) {
    fuse_microdrive_info *info = NULL;
    fuse_media_decision_id id = 0;
    fuse_host_operation_result result = fuse_host_copy_microdrive_info( slot, &info );
    if( result != FUSE_HOST_OPERATION_OK ) return result;
    int available = info->available, inserted = info->inserted;
    fuse_microdrive_info_free( info );
    if( !available ) return FUSE_HOST_OPERATION_MEDIA_ERROR;
    if( !inserted ) return fuse_host_insert_microdrive( slot, path, &id );
  }
  return FUSE_HOST_OPERATION_MEDIA_ERROR;
}

static inline fuse_host_operation_result
cocoa_run_startup_action( cocoa_startup_dispatch *dispatch, const char *path,
                          fuse_open_request *request )
{
  cocoa_startup_actions *actions = dispatch->actions;
  fuse_host_operation_result result;
  if( !*path ) return FUSE_HOST_OPERATION_INVALID_ARGUMENT;
  if( actions->cursor >= COCOA_START_SIMPLEIDE_MASTER && actions->cursor <= COCOA_START_ZXMMC )
    return cocoa_startup_storage( actions, path, request );
  if( actions->cursor >= COCOA_START_MDR1 && actions->cursor <= COCOA_START_MDR8 )
    return cocoa_startup_microdrive( path );
  switch( actions->cursor ) {
  case COCOA_START_RS232_RX:
    return fuse_host_connect_rs232( FUSE_RS232_RX, path );
  case COCOA_START_RS232_TX:
    return fuse_host_connect_rs232( FUSE_RS232_TX, path );
  case COCOA_START_SNET:
    /* 1.10.2 exposes only the two serial endpoints through the host API.
       Keep the legacy SinclairNET endpoint on the owner during startup. */
    if( !periph_is_active( PERIPH_TYPE_INTERFACE1 ) || if1_plug( path, 3 ) )
      return FUSE_HOST_OPERATION_MEDIA_ERROR;
    return FUSE_HOST_OPERATION_OK;
  case COCOA_START_PLUS3:
  case COCOA_START_BETA:
    return cocoa_startup_boot_disk( path, actions->cursor == COCOA_START_BETA,
                                    actions->argument[COCOA_START_SNAPSHOT] != NULL, request );
  case COCOA_START_PLUSD:
    return fuse_host_insert_disk_file( FUSE_DISK_CONTROLLER_PLUSD, 0, path, request );
  case COCOA_START_DISCIPLE:
    return fuse_host_insert_disk_file( FUSE_DISK_CONTROLLER_DISCIPLE, 0, path, request );
  case COCOA_START_DIDAKTIK:
    return fuse_host_insert_disk_file( FUSE_DISK_CONTROLLER_DIDAKTIK, 0, path, request );
  case COCOA_START_OPUS:
    return fuse_host_insert_disk_file( FUSE_DISK_CONTROLLER_OPUS, 0, path, request );
  case COCOA_START_DOCK:
    return cocoa_startup_dock( path );
  case COCOA_START_IF2:
    return fuse_host_insert_cartridge( FUSE_CARTRIDGE_INTERFACE2, path );
  case COCOA_START_SNAPSHOT:
    return fuse_host_open_file( path, request );
  case COCOA_START_SCREEN:
    return fuse_host_load_screenshot( actions->screen_format, path );
  case COCOA_START_TAPE:
    if( !actions->argument[COCOA_START_SNAPSHOT] )
      return fuse_host_open_file( path, request );
    /* A preceding snapshot owns the restored CPU state. Never autoload. */
    result = fuse_host_insert_tape_file( path, &request->id );
    if( request->id ) request->question = FUSE_OPEN_SAVE_TAPE;
    return result;
  case COCOA_START_PLAYBACK:
    return fuse_host_play_rzx( path, request );
  case COCOA_START_RECORD:
    return fuse_host_start_rzx_recording( path, dispatch->embed_snapshot );
  case COCOA_START_DEBUGGER:
    return worker_debugger_startup_command( path );
  default:
    /* Leave the unsupported kind and argument available for diagnosis. */
    return FUSE_HOST_OPERATION_INVALID_ARGUMENT;
  }
}

/* Run until blocked, failed or exhausted. Reentry while a host call is active
   must not overwrite the in-flight request. Never retry a failed operation. */
static inline fuse_host_operation_result
cocoa_dispatch_startup( cocoa_startup_dispatch *dispatch )
{
  cocoa_startup_actions *actions = dispatch->actions;
  const char *path;
  if( actions->active ) return actions->pending ? FUSE_HOST_OPERATION_NEEDS_DECISION :
                                                 FUSE_HOST_OPERATION_BUSY;
  while( ( path = cocoa_begin_startup_action( actions ) ) ) {
    fuse_open_request request = { 0 };
    fuse_host_operation_result result = cocoa_run_startup_action( dispatch, path, &request );
    if( cocoa_finish_startup_action( actions, 0, result, request.id ) )
      return FUSE_HOST_OPERATION_FAILED;
    dispatch->request = request;
    if( result != FUSE_HOST_OPERATION_OK ) return result;
  }
  return actions->error;
}

static inline int
cocoa_startup_question_matches( const cocoa_startup_dispatch *dispatch,
                                fuse_media_decision_id id, fuse_open_question question )
{
  return id && id == dispatch->actions->pending && id == dispatch->request.id &&
         dispatch->request.question == question;
}

/* A valid reply may transfer ownership to another question on the same
   action. Only advance when the host has finished the whole operation. */
static inline fuse_host_operation_result
cocoa_finish_startup_reply( cocoa_startup_dispatch *dispatch, fuse_media_decision_id id,
                            fuse_host_operation_result result, fuse_open_request next )
{
  if( result == FUSE_HOST_OPERATION_INVALID_ARGUMENT || result == FUSE_HOST_OPERATION_BUSY ||
      result == FUSE_HOST_OPERATION_STALE ) return result;
  if( cocoa_finish_startup_action( dispatch->actions, id, result, next.id ) )
    return FUSE_HOST_OPERATION_FAILED;
  dispatch->request = next;
  return result == FUSE_HOST_OPERATION_OK ? cocoa_dispatch_startup( dispatch ) : result;
}

/* NULL declines this mapping, not the snapshot. */
static inline fuse_host_operation_result
cocoa_answer_startup_joystick( cocoa_startup_dispatch *dispatch, fuse_media_decision_id id,
                              const fuse_host_joystick *slot )
{
  fuse_open_request next = { 0 };
  fuse_host_operation_result result;
  if( !cocoa_startup_question_matches( dispatch, id, FUSE_OPEN_MAP_JOYSTICK ) )
    return FUSE_HOST_OPERATION_STALE;
  result = fuse_host_answer_snapshot_joystick( id, slot, &next );
  return cocoa_finish_startup_reply( dispatch, id, result, next );
}

/* NULL explicitly cancels playback. Never substitute a previously opened
   snapshot or re-open the recording after a chooser has returned. */
static inline fuse_host_operation_result
cocoa_answer_startup_rzx_snapshot( cocoa_startup_dispatch *dispatch, fuse_media_decision_id id,
                                  const char *path )
{
  fuse_open_request next = { 0 };
  fuse_host_operation_result result;
  if( !cocoa_startup_question_matches( dispatch, id, FUSE_OPEN_RZX_EXTERNAL_SNAPSHOT ) )
    return FUSE_HOST_OPERATION_STALE;
  result = fuse_host_answer_rzx_external_snapshot( id, path, &next );
  return cocoa_finish_startup_reply( dispatch, id, result, next );
}

#endif
