/* Startup media questions. AppKit receives copied values only; the
   caller routes the reply to the owning worker before consuming it. */
#ifndef FUSE_COCOA_HOST_STARTUP_QUESTIONS_H
#define FUSE_COCOA_HOST_STARTUP_QUESTIONS_H

#import "controllers/FuseController.h"
#import "Emulator.h"
#import "EmulationSessionController.h"
#include "HostStartupDispatch.h"

/* Worker-only. On acceptance the worker takes the actions and returns to
   its normal run loop. Completion runs on the worker unless shutdown wins. */
typedef void (^cocoa_startup_completion)( fuse_host_operation_result );
@interface Emulator (HostStartup)
- (BOOL)parkStartup:(cocoa_startup_dispatch *)dispatch prompt:(BOOL)prompt
         completion:(cocoa_startup_completion)completion;
@end

typedef struct {
  ui_confirm_joystick_t joystick;
  fuse_media_decision_choice media;
  BOOL merge;
} cocoa_startup_choice;

typedef void (^cocoa_startup_reply)( fuse_media_decision_id, fuse_open_question,
                                     cocoa_startup_choice, NSString * );

static inline NSArray *
cocoa_disk_save_types( fuse_disk_controller controller )
{
  switch( controller ) {
  case FUSE_DISK_CONTROLLER_PLUS3: return @[ @"dsk" ];
  case FUSE_DISK_CONTROLLER_BETA: return @[ @"trd", @"scl", @"udi", @"fdi" ];
  case FUSE_DISK_CONTROLLER_DIDAKTIK: return @[ @"d40", @"d80" ];
  case FUSE_DISK_CONTROLLER_OPUS: return @[ @"opd", @"opu", @"dsk" ];
  default: return @[ @"mgt", @"img" ];
  }
}

static inline fuse_media_decision_choice
cocoa_choose_media_save( NSString *message, BOOL closing, NSString *title,
                         NSArray *types, NSString **path )
{
  NSAlert *alert = [NSAlert new];
  alert.messageText = message;
  alert.informativeText = closing ? @"Unsaved changes will be lost if you close it." :
                                    @"Unsaved changes will be lost if you replace it.";
  [alert addButtonWithTitle:@"Save"];
  [alert addButtonWithTitle:@"Don’t Save"];
  [alert addButtonWithTitle:@"Cancel"].keyEquivalent = @"\033";
  NSModalResponse answer = [alert runModal];
#if !__has_feature(objc_arc)
  [alert release];
#endif
  if( answer == NSAlertSecondButtonReturn ) return FUSE_MEDIA_DECISION_DISCARD;
  if( answer != NSAlertFirstButtonReturn ) return FUSE_MEDIA_DECISION_CANCEL;
  if( types ) {
    *path = [[FuseController singleton] chooseMediaSavePath:title types:types];
    if( ![*path length] ) return FUSE_MEDIA_DECISION_CANCEL;
  }
  return FUSE_MEDIA_DECISION_SAVE;
}

/* Quit blocks further host queries. Use only the copied request on AppKit. */
static inline fuse_media_decision_choice
cocoa_choose_quit_save( fuse_quit_request request, NSString **path )
{
  NSString *message, *title = nil;
  NSArray *types = nil;
  switch( request.media ) {
  case FUSE_QUIT_TAPE:
    message = @"Save changes to the current tape?";
    title = @"Write Tape As";
    types = @[ @"tzx", @"tap", @"pzx", @"csw" ];
    break;
  case FUSE_QUIT_FLOPPY:
    message = [NSString stringWithFormat:@"Save changes to the disk in drive %c?", 'A' + request.slot];
    title = @"Write Disk As";
    if( !request.has_save_target ) types = cocoa_disk_save_types( request.controller );
    break;
  case FUSE_QUIT_MICRODRIVE:
    message = [NSString stringWithFormat:@"Save changes to Microdrive %d?", request.slot + 1];
    title = [NSString stringWithFormat:@"Write Microdrive Cartridge %d As", request.slot + 1];
    if( !request.has_save_target ) types = @[ @"mdr" ];
    break;
  case FUSE_QUIT_MASS_STORAGE: {
    NSString *device;
    switch( request.mass_storage_controller ) {
    case PERIPH_TYPE_SIMPLEIDE: device = @"Simple 8-bit IDE"; break;
    case PERIPH_TYPE_ZXATASP: device = @"ZXATASP"; break;
    case PERIPH_TYPE_DIVIDE: device = @"DivIDE"; break;
    case PERIPH_TYPE_ZXCF: device = @"ZXCF"; break;
    case PERIPH_TYPE_DIVMMC: device = @"DivMMC"; break;
    case PERIPH_TYPE_ZXMMC: device = @"ZXMMC"; break;
    default: return FUSE_MEDIA_DECISION_CANCEL;
    }
    NSString *unit = request.mass_storage_unit == LIBSPECTRUM_IDE_SLAVE ? @" slave" : @"";
    message = [NSString stringWithFormat:@"Commit changes to the %@%@ drive image?", device, unit];
    break;
  }
  default: return FUSE_MEDIA_DECISION_CANCEL;
  }
  return cocoa_choose_media_save( message, YES, title, types, path );
}

/* Called on the worker. A disabled joystick prompt means None, not a
   cancelled snapshot. Still deliver asynchronously to avoid recursive turns. */
static inline BOOL
cocoa_present_media_question( fuse_open_request request, BOOL prompt, BOOL closing,
                              cocoa_startup_reply reply )
{
  if( !request.id || !reply ) return NO;
  BOOL confirm = settings_current.confirm_actions;
  NSString *name = nil;
  int inputs = 0;
  if( request.question == FUSE_OPEN_MAP_JOYSTICK ) {
    name = @(libspectrum_joystick_name( request.detail.joystick.type ));
    inputs = request.detail.joystick.inputs;
  } else if( request.question != FUSE_OPEN_RZX_EXTERNAL_SNAPSHOT &&
             request.question != FUSE_OPEN_SAVE_TAPE && request.question != FUSE_OPEN_SAVE_FLOPPY &&
             request.question != FUSE_OPEN_SAVE_MASS_STORAGE && request.question != FUSE_OPEN_MERGE_FLOPPY ) {
    return NO;
  }
  dispatch_async( dispatch_get_main_queue(), ^{
    if( [[EmulationSessionController instance] isStopping] ) return;
    NSString *path = nil;
    cocoa_startup_choice choice = { UI_CONFIRM_JOYSTICK_NONE, FUSE_MEDIA_DECISION_CANCEL, NO };
    if( request.question == FUSE_OPEN_RZX_EXTERNAL_SNAPSHOT ) {
      [[EmulationSessionController instance] releaseMouse];
      path = [[FuseController singleton] chooseReplaySnapshot];
    } else if( request.question == FUSE_OPEN_MAP_JOYSTICK ) {
      if( prompt ) {
        [[EmulationSessionController instance] releaseMouse];
        choice.joystick = [[FuseController singleton] chooseSnapshotJoystick:name inputs:inputs];
      }
    } else if( request.question == FUSE_OPEN_MERGE_FLOPPY ) {
      choice.merge = YES; /* Legacy Cocoa confirms queries when Confirm Actions is off. */
      if( confirm ) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"Try to merge both sides of this disk?";
        [alert addButtonWithTitle:@"Merge"];
        [alert addButtonWithTitle:@"Use Selected Side Only"].keyEquivalent = @"\033";
        choice.merge = [alert runModal] == NSAlertFirstButtonReturn;
#if !__has_feature(objc_arc)
        [alert release];
#endif
      }
    } else {
      BOOL tape = request.question == FUSE_OPEN_SAVE_TAPE;
      BOOL floppy = request.question == FUSE_OPEN_SAVE_FLOPPY;
      NSString *message = tape ? @"Save changes to the current tape?" :
        floppy ? @"Save changes to the current disk?" : @"Commit changes to the current drive image?";
      NSArray *types = tape ? @[ @"tzx", @"tap", @"pzx", @"csw" ] : nil;
      if( floppy && !request.detail.floppy.has_save_target )
        types = cocoa_disk_save_types( request.detail.floppy.controller );
      if( confirm ) [[EmulationSessionController instance] releaseMouse];
      choice.media = confirm ? cocoa_choose_media_save( message, closing,
        tape ? @"Write Tape As" : @"Write Disk As", types, &path ) : FUSE_MEDIA_DECISION_DISCARD;
    }
    if( ![[EmulationSessionController instance] isStopping] )
      reply( request.id, request.question, choice, path ? [NSString stringWithString:path] : nil );
  });
  return YES;
}

static inline fuse_host_operation_result
cocoa_consume_startup_reply( cocoa_startup_dispatch *dispatch, fuse_media_decision_id id,
                             fuse_open_question question, cocoa_startup_choice choice,
                             NSString *path )
{
  fuse_host_joystick slot;
  if( !cocoa_startup_question_matches( dispatch, id, question ) ) return FUSE_HOST_OPERATION_STALE;
  if( question == FUSE_OPEN_RZX_EXTERNAL_SNAPSHOT ) {
    const char *filename = path.fileSystemRepresentation;
    if( path && !filename ) return FUSE_HOST_OPERATION_INVALID_ARGUMENT;
    return cocoa_answer_startup_rzx_snapshot( dispatch, id, filename );
  }
  if( question != FUSE_OPEN_MAP_JOYSTICK ) {
    fuse_open_request next = { 0 };
    fuse_host_operation_result result;
    const char *filename = path.fileSystemRepresentation;
    if( path && !filename ) return FUSE_HOST_OPERATION_INVALID_ARGUMENT;
    switch( question ) {
    case FUSE_OPEN_MERGE_FLOPPY:
      result = fuse_host_answer_disk_merge( id, choice.merge );
      break;
    case FUSE_OPEN_SAVE_FLOPPY:
      result = fuse_host_answer_disk_eject( id, choice.media, filename, &next );
      break;
    case FUSE_OPEN_SAVE_TAPE:
      result = fuse_host_answer_tape_eject( id, choice.media, filename );
      break;
    case FUSE_OPEN_SAVE_MASS_STORAGE:
      result = fuse_host_answer_mass_storage_eject( id, choice.media );
      if( result == FUSE_HOST_OPERATION_OK &&
          dispatch->request.detail.mass_storage.controller == PERIPH_TYPE_SIMPLEIDE ) simpleide_reset( 0 );
      break;
    default: return FUSE_HOST_OPERATION_INVALID_ARGUMENT;
    }
    return cocoa_finish_startup_reply( dispatch, id, result, next );
  }
  if( path ) return FUSE_HOST_OPERATION_INVALID_ARGUMENT;
  switch( choice.joystick ) {
  case UI_CONFIRM_JOYSTICK_NONE: return cocoa_answer_startup_joystick( dispatch, id, NULL );
  case UI_CONFIRM_JOYSTICK_KEYBOARD: slot = FUSE_HOST_JOYSTICK_KEYBOARD; break;
  case UI_CONFIRM_JOYSTICK_JOYSTICK_1: slot = FUSE_HOST_JOYSTICK_1; break;
  case UI_CONFIRM_JOYSTICK_JOYSTICK_2: slot = FUSE_HOST_JOYSTICK_2; break;
  default: return FUSE_HOST_OPERATION_INVALID_ARGUMENT;
  }
  return cocoa_answer_startup_joystick( dispatch, id, &slot );
}

#endif
