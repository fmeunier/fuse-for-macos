/* FuseController.m: Routines for dealing with the Cocoa user interface
   Copyright (c) 2000-2017 Philip Kendall, Russell Marks, Fredrick Meunier,
                           Mark Grebe <atarimac@cox.net>

   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.

   This program is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
   GNU General Public License for more details.

   You should have received a copy of the GNU General Public License
   along with this program; if not, write to the Free Software
   Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA 02111-1307 USA

   Author contact information:

   E-mail: pak21-fuse@srcf.ucam.org

*/

#include <config.h>
#include <limits.h>
#include <string.h>
#include <ctype.h>

#import "DebuggerController.h"
#import "FuseController.h"
#import "KeyboardController.h"
#import "LoadBinaryController.h"
#import "MemoryBrowserController.h"
#import "PokeFinderController.h"
#import "PokeMemoryController.h"
#import "PreferencesController.h"
#import "RollbackController.h"
#import "SaveBinaryController.h"
#import "TapeBrowserController.h"

#import "EmulationSessionController.h"

#import <Sparkle/Sparkle.h>

#include "debugger/debugger.h"
#include "event.h"
#include "fuse.h"
#include "if1.h"
#include "libspectrum.h"
#include "movie.h"
#include "rzx.h"
#include "psg.h"
#include "settings.h"
#include "snapshot.h"
#include "tape.h"
#include "timer.h"
#include "ui.h"
#include "ui/cocoa/cocoaui.h"
#include "uimedia.h"
#include "uidisplay.h"
#include "utils.h"

static char* cocoaui_openpanel_get_filename( NSString *title, NSArray *fileTypes );
static char* cocoaui_savepanel_get_filename( NSString *title, NSArray *fileTypes );
static void cocoaui_disk_eject( int drive );
static void cocoaui_disk_save( int drive, int saveas );
static void cocoaui_disk_flip( int drive, int flip );
static void cocoaui_disk_write_protect( int drive, int wrprot );
static void cocoaui_mdr_eject( int drive );
static void cocoaui_mdr_save( int drive, int saveas );
int cocoaui_confirm( const char *message );

static BOOL sparkle_updater_configured();

static int dockEject = 0;
static int didaktik80Snap = 0;
static int if2Eject = 0;
static int diskPlus3EjectA = 0;
static int diskPlus3EjectB = 0;
static int diskTrdosEjectA = 0;
static int diskTrdosEjectB = 0;
static int diskOpusEjectA = 0;
static int diskOpusEjectB = 0;
static int diskPlusDEjectA = 0;
static int diskPlusDEjectB = 0;
static int diskDiscipleEjectA = 0;
static int diskDiscipleEjectB = 0;
static int diskDidaktikEjectA = 0;
static int diskDidaktikEjectB = 0;
static BOOL diskPlus3FlipA = NO;
static BOOL diskPlus3FlipB = NO;
static BOOL diskTrDosFlipA = NO;
static BOOL diskTrDosFlipB = NO;
static BOOL diskOpusFlipA = NO;
static BOOL diskOpusFlipB = NO;
static BOOL diskPlusDFlipA = NO;
static BOOL diskPlusDFlipB = NO;
static BOOL diskDiscipleFlipA = NO;
static BOOL diskDiscipleFlipB = NO;
static BOOL diskDidaktikFlipA = NO;
static BOOL diskDidaktikFlipB = NO;
static BOOL diskPlus3WpA = NO;
static BOOL diskPlus3WpB = NO;
static BOOL diskTrDosWpA = NO;
static BOOL diskTrDosWpB = NO;
static BOOL diskOpusWpA = NO;
static BOOL diskOpusWpB = NO;
static BOOL diskPlusDWpA = NO;
static BOOL diskPlusDWpB = NO;
static BOOL diskDiscipleWpA = NO;
static BOOL diskDiscipleWpB = NO;
static BOOL diskDidaktikWpA = NO;
static BOOL diskDidaktikWpB = NO;
static int record = 1;
static int recordFromSnapshot = 1;
static int play = 1;
static int stop = 0;
static int insert_snap = 0;
static int rollback = 0;
static int rollback_to = 0;
static int movieRecord = 1;
static int movieRecordFromSnapshot = 1;
static int movieStop = 0;
static int moviePause = 0;
static int multiface = 0;
static int recordPsg = 1;
static int stopPsg = 0;
static int ideDivideEjectMaster = 0;
static int ideDivideEjectSlave = 0;
static int ideSimple8BitEjectMaster = 0;
static int ideSimple8BitEjectSlave = 0;
static int ideZxataspEjectMaster = 0;
static int ideZxataspEjectSlave = 0;
static int ideZxcfEject = 0;
static int ideDivmmcEject = 0;
static int ideZxmmcEject = 0;
static int if1M1Eject = 0;
static int if1M2Eject = 0;
static int if1M3Eject = 0;
static int if1M4Eject = 0;
static int if1M5Eject = 0;
static int if1M6Eject = 0;
static int if1M7Eject = 0;
static int if1M8Eject = 0;
static int profileStart = 1;
static int profileStop = 0;
static int playTape = 1;

/* True if we were paused via the Machine/Pause menu item */
static int paused = 0;

static NSMutableArray *allFileTypes = nil;
static NSMutableArray *dckFileTypes = nil;
static NSMutableArray *ideFileTypes = nil;
static NSMutableArray *mdrFileTypes = nil;
static NSMutableArray *plus3FileTypes = nil;
static NSMutableArray *romFileTypes = nil;
static NSMutableArray *rzxFileTypes = nil;
static NSMutableArray *scrFileTypes = nil;
static NSMutableArray *snapFileTypes = nil;
static NSMutableArray *tapeFileTypes = nil;
static NSMutableArray *betaFileTypes = nil;
static NSMutableArray *plusdFileTypes = nil;
static NSMutableArray *opusFileTypes = nil;
static NSMutableArray *didaktikFileTypes = nil;
static NSMutableArray *pokFileTypes = nil;

static NSSavePanel *sPanel = nil;

static BOOL
sparkle_updater_configured()
{
  NSBundle *bundle = [NSBundle mainBundle];
  NSString *feed_url = [bundle objectForInfoDictionaryKey:@"SUFeedURL"];
  NSString *public_key = [bundle objectForInfoDictionaryKey:@"SUPublicEDKey"];

  if( ![feed_url isKindOfClass:[NSString class]] ||
      ![public_key isKindOfClass:[NSString class]] ) {
    return NO;
  }

  return [feed_url length] > 0 && [public_key length] > 0;
}

#define QZ_s      0x01
#define QZ_h      0x04
#define QZ_z      0x06
#define QZ_b      0x0B
#define QZ_q      0x0C
#define QZ_r      0x0F
#define QZ_o      0x1F
#define QZ_p      0x23
#define QZ_j      0x26
#define QZ_k      0x28
#define QZ_SLASH  0x2C
#define QZ_PERIOD 0x2F

static int
get_microdrive_no( int tag ) {
  switch( tag ) {
  case 30:  case 31:  case 32:  case 33:  case 34:  return 0; break;
  case 80:  case 81:  case 82:  case 83:  case 84:  return 1; break;
  case 90:  case 91:  case 92:  case 93:  case 94:  return 2; break;
  case 100: case 101: case 102: case 103: case 104: return 3; break;
  case 110: case 111: case 112: case 113: case 114: return 4; break;
  case 120: case 121: case 122: case 123: case 124: return 5; break;
  case 130: case 131: case 132: case 133: case 134: return 6; break;
  case 140: case 141: case 142: case 143: case 144: return 7; break;
  }

  return 0;
}

static int
is_beta_active( void ) {
  return ( machine_current->capabilities &
                      LIBSPECTRUM_MACHINE_CAPABILITY_TRDOS_DISK ||
           periph_is_active( PERIPH_TYPE_BETA128 ) ||
           periph_is_active( PERIPH_TYPE_BETA128_PENTAGON ) ||
           periph_is_active( PERIPH_TYPE_BETA128_PENTAGON_LATE ) );
}

@implementation FuseController

static FuseController *singleton = nil;

static NSString * const recent_snapshots_key = @"recentsnapshots";
static const NSUInteger recent_snapshots_limit = 10;
static const NSTimeInterval sparkle_updater_start_delay = 0.5;

+ (FuseController *)singleton
{
  return singleton ? singleton : [[self alloc] init];
}

- (id)init
{
  if ( singleton ) {
    [self dealloc];
  } else {
    [super init];
    singleton = self;
    [self beginHostLaunch];

    NSArray *compressedFileTypes = @[@"gz", @"GZ", @"bz2", @"BZ2", @"zip",
                                     @"ZIP"];

    sparkleUpdaterStarted = NO;

    snapFileTypes = [NSMutableArray arrayWithObjects:@"ezx", @"EZX",
                      @"mgtsnp", @"MGTSNP",
                      @"s", @"S", @"slt", @"SLT", @"sna", @"SNA",
                      @"snapshot", @"SNAPSHOT", @"sp", @"SP", @"szx",
                      @"SZX", @"zx-state", @"ZX-STATE", @"snp", @"SNP",
                      @"z80", @"Z80", @"zxs", @"ZXS", nil];
    [snapFileTypes retain];

    dckFileTypes = [NSMutableArray arrayWithObjects:@"dck", @"DCK", nil];
    [dckFileTypes retain];

    romFileTypes = [NSMutableArray arrayWithObjects:@"rom", @"ROM", nil];
    [romFileTypes retain];

    ideFileTypes = [NSMutableArray arrayWithObjects:@"hdf", @"HDF", nil];
    [ideFileTypes retain];

    mdrFileTypes = [NSMutableArray arrayWithObjects:@"mdr", @"MDR", nil];
    [mdrFileTypes retain];

    rzxFileTypes = [NSMutableArray arrayWithObjects:@"rzx", @"RZX", nil];
    [rzxFileTypes retain];

    scrFileTypes = [NSMutableArray arrayWithObjects:@"scr", @"SCR", @"mlt",
                    @"MLT", nil];
    [scrFileTypes retain];

    tapeFileTypes = [NSMutableArray arrayWithObjects:@"csw", @"ltp", @"pzx",
                      @"raw", @"spc", @"sta", @"tap", @"tzx", @"wav", @"CSW",
                      @"LTP", @"PZX", @"RAW", @"SPC", @"STA", @"TAP", @"TZX",
                      @"WAV", nil];
    [tapeFileTypes retain];

    plus3FileTypes = [NSMutableArray arrayWithObjects:@"dsk", @"DSK", nil];
    [plus3FileTypes retain];

    betaFileTypes = [NSMutableArray arrayWithObjects:@"trd", @"TRD", @"scl",
                        @"SCL", @"udi", @"UDI", @"fdi", @"FDI", nil];
    [betaFileTypes retain];

    plusdFileTypes = [NSMutableArray arrayWithObjects:@"dsk", @"DSK", @"mgt",
                                                      @"MGT",  @"img", @"IMG",
                                                      nil];
    [plusdFileTypes retain];

    if( sparkle_updater_configured() ) {
      sparkleUpdaterController =
        [[SPUStandardUpdaterController alloc] initWithStartingUpdater:NO
                                                      updaterDelegate:nil
                                                   userDriverDelegate:nil];
    }

    opusFileTypes = [NSMutableArray arrayWithObjects:@"dsk", @"DSK", @"opd",
                                                      @"OPD",  @"opu", @"OPU",
                                                      nil];
    [opusFileTypes retain];

    didaktikFileTypes = [NSMutableArray arrayWithObjects:@"d40", @"D40", @"d80",
                                                         @"D80", nil];
    [didaktikFileTypes retain];
    
    pokFileTypes = [NSMutableArray arrayWithObjects:@"pok", @"POK", nil];
    [pokFileTypes retain];
    
    allFileTypes = [NSMutableArray arrayWithArray:snapFileTypes];
    [allFileTypes addObjectsFromArray:dckFileTypes];
    [allFileTypes addObjectsFromArray:romFileTypes];
    [allFileTypes addObjectsFromArray:ideFileTypes];
    [allFileTypes addObjectsFromArray:mdrFileTypes];
    [allFileTypes addObjectsFromArray:rzxFileTypes];
    [allFileTypes addObjectsFromArray:scrFileTypes];
    [allFileTypes addObjectsFromArray:tapeFileTypes];
    [allFileTypes addObjectsFromArray:plus3FileTypes];
    [allFileTypes addObjectsFromArray:betaFileTypes];
    [allFileTypes addObjectsFromArray:opusFileTypes];
    [allFileTypes addObjectsFromArray:plusdFileTypes];
    [allFileTypes addObjectsFromArray:didaktikFileTypes];
    [allFileTypes addObjectsFromArray:pokFileTypes];
    [allFileTypes retain];

    [snapFileTypes addObjectsFromArray:compressedFileTypes];
    [dckFileTypes addObjectsFromArray:compressedFileTypes];
    [romFileTypes addObjectsFromArray:compressedFileTypes];
    [ideFileTypes addObjectsFromArray:compressedFileTypes];
    [mdrFileTypes addObjectsFromArray:compressedFileTypes];
    [rzxFileTypes addObjectsFromArray:compressedFileTypes];
    [scrFileTypes addObjectsFromArray:compressedFileTypes];
    [tapeFileTypes addObjectsFromArray:compressedFileTypes];
    [plus3FileTypes addObjectsFromArray:compressedFileTypes];
    [betaFileTypes addObjectsFromArray:compressedFileTypes];
    [opusFileTypes addObjectsFromArray:compressedFileTypes];
    [plusdFileTypes addObjectsFromArray:compressedFileTypes];
    [didaktikFileTypes addObjectsFromArray:compressedFileTypes];
    [allFileTypes addObjectsFromArray:compressedFileTypes];

  }

  return singleton;
}

- (IBAction)disk_eject_a:(id)sender
{
  cocoaui_disk_eject( 0 );
}

- (IBAction)disk_save_a:(id)sender
{
  cocoaui_disk_save( 0, 0 );
}

- (IBAction)disk_save_as_a:(id)sender
{
  cocoaui_disk_save( 0, 1 );
}

- (IBAction)disk_write_protect_a:(id)sender
{
  cocoaui_disk_write_protect( 0, [sender state] == NSOffState );
}

- (IBAction)disk_flip_a:(id)sender
{
  cocoaui_disk_flip( 0, [sender state] == NSOffState );
}

- (IBAction)disk_eject_b:(id)sender
{
  cocoaui_disk_eject( 1 );
}

- (IBAction)disk_save_b:(id)sender
{
  cocoaui_disk_save( 1, 0 );
}

- (IBAction)disk_save_as_b:(id)sender
{
  cocoaui_disk_save( 1, 1 );
}

- (IBAction)disk_write_protect_b:(id)sender
{
  cocoaui_disk_write_protect( 1, [sender state] == NSOffState );
}

- (IBAction)disk_flip_b:(id)sender
{
  cocoaui_disk_flip( 1, [sender state] == NSOffState );
}

- (IBAction)disk_open_a:(id)sender
{
  [self openDisk:0];
}

- (IBAction)disk_new_a:(id)sender
{
  [self newDisk:0];
}

- (IBAction)disk_open_b:(id)sender
{
  [self openDisk:1];
}

- (IBAction)disk_new_b:(id)sender
{
  [self newDisk:1];
}

- (IBAction)cart_eject:(id)sender
{
  [[EmulationSessionController instance] pause];

  if ( libspectrum_machine_capabilities( machine_current->machine ) &
        LIBSPECTRUM_MACHINE_CAPABILITY_TIMEX_DOCK ) {
    [[EmulationSessionController instance] dckEject];
  } else {
    [[EmulationSessionController instance] if2Eject];
  }

  [[EmulationSessionController instance] unpause];
}

- (IBAction)cart_open:(id)sender
{
  int error;
  char *filename = NULL;
  NSArray *fileTypes;
  NSString *message;

  [[EmulationSessionController instance] pause];

  if ( libspectrum_machine_capabilities( machine_current->machine ) &
        LIBSPECTRUM_MACHINE_CAPABILITY_TIMEX_DOCK ) {
    message = @"Insert Timex dock cartridge";
    fileTypes = dckFileTypes;
  } else {
    message = @"Insert Interface II cartridge";
    fileTypes = romFileTypes;
  }

  filename = cocoaui_openpanel_get_filename( message, fileTypes );

  if( !filename ) { [[EmulationSessionController instance] unpause]; return; }

  if ( libspectrum_machine_capabilities( machine_current->machine ) &
        LIBSPECTRUM_MACHINE_CAPABILITY_TIMEX_DOCK ) {
    error = [[EmulationSessionController instance] dckInsert:filename];
  } else {
    error = [[EmulationSessionController instance] if2Insert:filename];
  }

  if(error) goto error;

  [self addRecentSnapshot:filename];

error:
  free( filename );

  [[EmulationSessionController instance] unpause];
}

- (IBAction)dock_open:(id)sender
{
  int error;
  char *filename = NULL;

  [[EmulationSessionController instance] pause];

  filename = cocoaui_openpanel_get_filename( @"Insert Timex dock cartridge", dckFileTypes );

  if( !filename ) { [[EmulationSessionController instance] unpause]; return; }

  error = [[EmulationSessionController instance] dckInsert:filename];
  if(error) goto error;

  [self addRecentSnapshot:filename];

error:
  free( filename );

  [[EmulationSessionController instance] unpause];
}

- (IBAction)dock_eject:(id)sender
{
  [[EmulationSessionController instance] pause];

  [[EmulationSessionController instance] dckEject];

  [[EmulationSessionController instance] unpause];
}

- (IBAction)if2_open:(id)sender
{
  int error;
  char *filename = NULL;

  [[EmulationSessionController instance] pause];

  filename = cocoaui_openpanel_get_filename( @"Insert Interface II cartridge", romFileTypes );

  if( !filename ) { [[EmulationSessionController instance] unpause]; return; }

  error = [[EmulationSessionController instance] if2Insert:filename];
  if(error) goto error;

  [self addRecentSnapshot:filename];

error:
  free( filename );

  [[EmulationSessionController instance] unpause];
}

- (IBAction)if2_eject:(id)sender
{
  [[EmulationSessionController instance] pause];

  [[EmulationSessionController instance] if2Eject];

  [[EmulationSessionController instance] unpause];
}

- (IBAction)ide_insert:(id)sender
{
  int error=0;
  char *filename = NULL;
  libspectrum_ide_unit unit;

  [[EmulationSessionController instance] pause];

  filename = cocoaui_openpanel_get_filename( @"Insert hard disk file", ideFileTypes );

  if( !filename ) { [[EmulationSessionController instance] unpause]; return; }

  unit = [sender tag] == 41 ? LIBSPECTRUM_IDE_MASTER : LIBSPECTRUM_IDE_SLAVE;

  if( settings_current.divide_enabled ) {
    error = [[EmulationSessionController instance] divideInsert:filename inUnit:unit];
  } else if( settings_current.simpleide_active ) {
    error = [[EmulationSessionController instance] simpleideInsert:filename inUnit:unit];
  } else if( settings_current.zxatasp_active ) {
    error = [[EmulationSessionController instance] zxataspInsert:filename inUnit:unit];
  } else if( settings_current.zxcf_active ) {
    error = [[EmulationSessionController instance] zxcfInsert:filename];
  } else if( settings_current.divmmc_enabled ) {
    error = [[EmulationSessionController instance] divmmcInsert:filename];
  } else if( settings_current.zxmmc_enabled ) {
    error = [[EmulationSessionController instance] zxmmcInsert:filename];
  }

  if(error) goto error;

  [self addRecentSnapshot:filename];

error:
  free( filename );

  [[EmulationSessionController instance] unpause];
}

- (IBAction)ide_commit:(id)sender
{
  libspectrum_ide_unit unit;

  [[EmulationSessionController instance] pause];

  unit = [sender tag] == 51 ? LIBSPECTRUM_IDE_MASTER : LIBSPECTRUM_IDE_SLAVE;

  if( settings_current.divide_enabled ) {
    [[EmulationSessionController instance] divideCommit:unit];
  } else if( settings_current.simpleide_active ) {
    [[EmulationSessionController instance] simpleideCommit:unit];
  } else if( settings_current.zxatasp_active ) {
    [[EmulationSessionController instance] zxataspCommit:unit];
  } else if( settings_current.zxcf_active ) {
    [[EmulationSessionController instance] zxcfCommit];
  }

  [[EmulationSessionController instance] unpause];
}

- (IBAction)ide_eject:(id)sender
{
  libspectrum_ide_unit unit;

  unit = [sender tag] == 61 ? LIBSPECTRUM_IDE_MASTER : LIBSPECTRUM_IDE_SLAVE;

  if( settings_current.divide_enabled ) {
    [[EmulationSessionController instance] divideEject:unit];
  } else if( settings_current.simpleide_active ) {
    [[EmulationSessionController instance] simpleideEject:unit];
  } else if( settings_current.zxatasp_active ) {
    [[EmulationSessionController instance] zxataspEject:unit];
  } else if( settings_current.zxcf_active ) {
    [[EmulationSessionController instance] zxcfEject];
  }
}

- (IBAction)mdr_insert_new:(id)sender
{
  [[EmulationSessionController instance] if1MdrNew:get_microdrive_no( [sender tag] )];
}

- (IBAction)mdr_insert:(id)sender
{
  char *filename = NULL;

  [[EmulationSessionController instance] pause];

  filename = cocoaui_openpanel_get_filename( @"Insert microdrive disk file", mdrFileTypes );
  if( !filename ) { [[EmulationSessionController instance] unpause]; return; }

  [[EmulationSessionController instance] if1MdrInsert:filename
                                     inDrive:get_microdrive_no( [sender tag] )];

  [self addRecentSnapshot:filename];

  free( filename );

  [[EmulationSessionController instance] unpause];
}

- (IBAction)mdr_eject:(id)sender
{
  cocoaui_mdr_eject( get_microdrive_no( [sender tag] ) );
}

- (IBAction)mdr_save:(id)sender
{
  cocoaui_mdr_save( get_microdrive_no( [sender tag] ), 0 );
}

- (IBAction)mdr_save_as:(id)sender
{
  cocoaui_mdr_save( get_microdrive_no( [sender tag] ), 1 );
}

- (IBAction)mdr_writep:(id)sender
{
  int no = get_microdrive_no( [sender tag] );

  [[EmulationSessionController instance] if1MdrWriteProtect:[sender state] == NSOffState
                                inDrive:no];
}

- (IBAction)open:(id)sender
{
  char *filename = NULL;

  if( !settings_current.full_screen ) {
    [[EmulationSessionController instance] pause];

    filename = cocoaui_openpanel_get_filename( @"Open Spectrum File", allFileTypes );

    if( !filename ) { [[EmulationSessionController instance] unpause]; return; }

    [self addRecentSnapshot:filename];

    [self openFile:filename];

    free(filename);

    [[EmulationSessionController instance] unpause];
  }
  [self releaseCmdKeys:@"o" withCode:QZ_o];
}

- (IBAction)reset:(id)sender
{
  [[EmulationSessionController instance] pause];

  [[EmulationSessionController instance] reset];

  [[EmulationSessionController instance] unpause];
}

- (IBAction)nmi:(id)sender
{
  [[EmulationSessionController instance] pause];

  [[EmulationSessionController instance] nmi];

  [[EmulationSessionController instance] unpause];
}

- (IBAction)rzx_play:(id)sender
{
  char *recording;

  if( rzx_playback || rzx_recording ) return;

  [[EmulationSessionController instance] pause];

  recording = cocoaui_openpanel_get_filename( @"Start Replay", rzxFileTypes );

  if( !recording ) { [[EmulationSessionController instance] unpause]; return; }

  [self openFile:recording];

  free( recording );

  display_refresh_all();

  [[EmulationSessionController instance] unpause];
}

- (IBAction)rzx_insert_snap:(id)sender
{
  [[EmulationSessionController instance] rzxInsertSnap];
  [self releaseCmdKeys:@"b" withCode:QZ_b];
}

- (IBAction)rzx_rollback:(id)sender
{
  [[EmulationSessionController instance] rzxRollback];
  [self releaseCmdKeys:@"z" withCode:QZ_z];
}

- (IBAction)rzx_start:(id)sender
{
  char *recording;

  if( rzx_playback || rzx_recording ) return;

  [[EmulationSessionController instance] pause];

  recording = cocoaui_savepanel_get_filename( @"Start Recording", @[@"rzx"] );
  if( !recording ) { [[EmulationSessionController instance] unpause]; return; }

  [[EmulationSessionController instance] rzxStartRecording:recording embedSnapshot:1];

  free( recording );

  ui_menu_activate( UI_MENU_ITEM_RECORDING, 1 );

  [[EmulationSessionController instance] unpause];
}

- (IBAction)rzx_start_snap:(id)sender
{
  char *snap, *recording;

  if( rzx_playback || rzx_recording ) return;

  [[EmulationSessionController instance] pause];

  snap = cocoaui_openpanel_get_filename( @"Load Snapshot", snapFileTypes );
  if( !snap ) { [[EmulationSessionController instance] unpause]; return; }

  recording = cocoaui_savepanel_get_filename( @"Start Recording", @[@"rzx"] );
  if( !recording ) { free( snap ); [[EmulationSessionController instance] unpause]; return; }

  if( snapshot_read( snap ) ) {
    free( snap ); free( recording ); [[EmulationSessionController instance] unpause]; return;
  }

  [[EmulationSessionController instance] rzxStartRecording:recording
                                embedSnapshot:settings_current.embed_snapshot];

  free( snap );
  free( recording );

  display_refresh_all();

  ui_menu_activate( UI_MENU_ITEM_RECORDING, 1 );

  [[EmulationSessionController instance] unpause];
}

- (IBAction)rzx_stop:(id)sender
{
  [[EmulationSessionController instance] rzxStop];

  ui_menu_activate( UI_MENU_ITEM_RECORDING, 0 );
}

- (IBAction)rzx_continue:(id)sender
{
  char *rzx_filename;
  int error;
  
  if( rzx_playback || rzx_recording ) return;
  
  [[EmulationSessionController instance] pause];
  
  rzx_filename = cocoaui_openpanel_get_filename( @"Continue Recording", rzxFileTypes );
  if( !rzx_filename ) { [[EmulationSessionController instance] unpause]; return; }
  
  error = [[EmulationSessionController instance] rzxContinueRecording:rzx_filename];
  
  if( error != LIBSPECTRUM_ERROR_NONE ) {
    ui_error( UI_ERROR_WARNING, "RZX file cannot be continued" );
  }
  
  free( rzx_filename );
  
  ui_menu_activate( UI_MENU_ITEM_RECORDING, 1 );
  
  [[EmulationSessionController instance] unpause];
}

- (IBAction)rzx_finalise:(id)sender
{
  char *rzx_filename;
  int error;
  
  if( rzx_playback || rzx_recording ) return;
  
  [[EmulationSessionController instance] pause];
  
  rzx_filename = cocoaui_openpanel_get_filename( @"Finalise Recording", rzxFileTypes );
  if( !rzx_filename ) { [[EmulationSessionController instance] unpause]; return; }
  
  error = [[EmulationSessionController instance] rzxFinaliseRecording:rzx_filename];
  
  if( error == LIBSPECTRUM_ERROR_NONE ) {
    ui_error( UI_ERROR_INFO, "Emulator recording file finalised" );
  } else {
    ui_error( UI_ERROR_WARNING, "Emulator recording file cannot be finalised" );
  }
  
  free( rzx_filename );
  
  [[EmulationSessionController instance] unpause];
}

- (IBAction)psg_start:(id)sender
{
  char *psgfile;

  if( psg_recording ) return;

  [[EmulationSessionController instance] pause];

  psgfile = cocoaui_savepanel_get_filename( @"Start AY Sound Recording", @[@"psg"] );
  if( !psgfile ) { [[EmulationSessionController instance] unpause]; return; }

  [[EmulationSessionController instance] psgStart:psgfile];

  free( psgfile );

  display_refresh_all();

  ui_menu_activate( UI_MENU_ITEM_AY_LOGGING, 1 );

  [[EmulationSessionController instance] unpause];
}

- (IBAction)psg_stop:(id)sender
{
  if ( !psg_recording ) return;
  [[EmulationSessionController instance] psgStop];

  ui_menu_activate( UI_MENU_ITEM_AY_LOGGING, 0 );
}

- (IBAction)save_as:(id)sender
{
  char *filename = NULL;

  if( !settings_current.full_screen ) {
    [[EmulationSessionController instance] pause];

    filename = cocoaui_savepanel_get_filename( @"Save Snapshot As", @[@"szx", @"z80", @"sna"] );

    if( !filename ) goto save_as_exit;

    if( ![[EmulationSessionController instance] snapshotWrite:filename] )
      [self addRecentSnapshot:filename];

    free( filename );

save_as_exit:
    [[EmulationSessionController instance] unpause];
  }
  [self releaseCmdKeys:@"s" withCode:QZ_s];
}

- (IBAction)open_screen:(id)sender
{
  char *filename = NULL;

  [[EmulationSessionController instance] pause];

  filename = cocoaui_openpanel_get_filename( @"Open Screenshot", scrFileTypes );

  if( !filename ) { [[EmulationSessionController instance] unpause]; return; }

  [[EmulationSessionController instance] screenshotScrRead:filename];

  [self addRecentSnapshot:filename];

  free( filename );

  display_refresh_all();

  [[EmulationSessionController instance] unpause];
}

- (IBAction)pause:(id)sender
{
  int error;

  if( paused ) {
    paused = 0;
    ui_statusbar_update( UI_STATUSBAR_ITEM_PAUSED,
                         UI_STATUSBAR_STATE_INACTIVE );
    [[EmulationSessionController instance] unpause];
  } else {
    [[EmulationSessionController instance] pause];

    /* Stop recording any competition mode RZX file */
    if( rzx_recording && rzx_competition_mode ) {
      ui_error( UI_ERROR_INFO, "Stopping competition mode RZX recording" );
      error = rzx_stop_recording(); if( error ) return;
    }

    paused = 1;
    ui_statusbar_update( UI_STATUSBAR_ITEM_PAUSED, UI_STATUSBAR_STATE_ACTIVE );
  }
  [self setPauseState];
}

- (IBAction)profiler_start:(id)sender
{
  [[EmulationSessionController instance] profileStart];
}

- (IBAction)profiler_stop:(id)sender
{
  char *filename = NULL;

  [[EmulationSessionController instance] pause];

  filename = cocoaui_savepanel_get_filename( @"Save Profile Data As", @[@"profile"] );
  if( !filename ) { [[EmulationSessionController instance] unpause]; return; }

  [[EmulationSessionController instance] profileFinish:filename];

  free( filename );

  [[EmulationSessionController instance] unpause];
}

- (IBAction)save_screen:(id)sender
{
  char *filename = NULL;

  [[EmulationSessionController instance] pause];

  filename = cocoaui_savepanel_get_filename( @"Save Screenshot As",
                                             @[@"scr", @"mlt"] );

  if( !filename ) { [[EmulationSessionController instance] unpause]; return; }

  if( ![[EmulationSessionController instance] screenshotScrWrite:filename] )
    [self addRecentSnapshot:filename];

  free( filename );

  [[EmulationSessionController instance] unpause];
}

- (IBAction)export_screen:(id)sender
{
  char *filename = NULL;

  [[EmulationSessionController instance] pause];

  filename = cocoaui_savepanel_get_filename( @"Export Screenshot", @[@"png", @"tiff", @"bmp", @"jpg", @"gif"] );

  if( !filename ) { [[EmulationSessionController instance] unpause]; return; }

  [[EmulationSessionController instance] screenshotWrite:filename];

  free( filename );

  [[EmulationSessionController instance] unpause];
}

- (IBAction)fullscreen:(id)sender
{
  [[EmulationSessionController instance] fullscreen];
}

- (IBAction)hard_reset:(id)sender
{
  [[EmulationSessionController instance] pause];

  [[EmulationSessionController instance] hard_reset];

  [[EmulationSessionController instance] unpause];
}

- (IBAction)joystick_keyboard:(id)sender
{
  [[EmulationSessionController instance] joystickToggleKeyboard];
  [self releaseCmdKeys:@"j" withCode:QZ_j];
}

- (IBAction)keyboard_recreated:(id)sender
{
  [[EmulationSessionController instance] keyboardToggleRecreatedZXSpectrum];
  [self releaseCmdKeys:@"r" withCode:QZ_r];
}

- (IBAction)keyboard_arrows_shifted:(id)sender
{
  [[EmulationSessionController instance] keyboardToggleArrowsShifted];
}

- (IBAction)tape_clear:(id)sender
{
  [[EmulationSessionController instance] tapeClear];
}

- (IBAction)tape_open:(id)sender
{
  char *filename = NULL;

  [[EmulationSessionController instance] pause];

  filename = cocoaui_openpanel_get_filename( @"Open Tape", tapeFileTypes );

  if( !filename ) { [[EmulationSessionController instance] unpause]; return; }

  [[EmulationSessionController instance] tapeOpen:filename];

  [self addRecentSnapshot:filename];

  free( filename );

  [[EmulationSessionController instance] unpause];
}

- (IBAction)tape_play:(id)sender
{
  [[EmulationSessionController instance] tapeTogglePlay];
  [self releaseCmdKeys:@"p" withCode:QZ_p];
}

- (IBAction)tape_rewind:(id)sender
{
  [[EmulationSessionController instance] tapeRewind];
}

- (IBAction)tape_write:(id)sender
{
  [self tapeWrite];
}

- (IBAction)tape_record:(id)sender
{
  [[EmulationSessionController instance] tapeToggleRecord];
}

- (IBAction)movie_record:(id)sender
{
  char *filename = NULL;
  
  [[EmulationSessionController instance] pause];
  
  filename = cocoaui_savepanel_get_filename( @"Record Movie File", @[@"fmf"] );
  
  if( !filename ) { [[EmulationSessionController instance] unpause]; return; }
  
  [[EmulationSessionController instance] movieStartRecording:filename];
  
  free( filename );
  
  [[EmulationSessionController instance] unpause];
}

- (IBAction)movie_record_from_rzx:(id)sender
{
  char *rzx_file, *fmf_file;
  
  if( rzx_playback || rzx_recording || movie_recording ) return;
  
  [[EmulationSessionController instance] pause];
  
  rzx_file = cocoaui_openpanel_get_filename( @"Load Recording", rzxFileTypes );
  if( !rzx_file ) { [[EmulationSessionController instance] unpause]; return; }
  
  rzx_start_playback( rzx_file, 1 );
  free( rzx_file );
  display_refresh_all();
  
  if( rzx_playback ) {
    fmf_file = cocoaui_savepanel_get_filename( @"Record Movie File", @[@"fmf"] );
    if( !fmf_file ) {
      rzx_stop_playback( 1 );
      [[EmulationSessionController instance] unpause];
      return;
    }
    
    [[EmulationSessionController instance] movieStartRecording:fmf_file];
    
    free( fmf_file );
    ui_menu_activate( UI_MENU_ITEM_RECORDING, 1 );
  }
  
  [[EmulationSessionController instance] unpause];
}

- (IBAction)movie_pause:(id)sender
{
  [[EmulationSessionController instance] movieTogglePause];
}

- (IBAction)movie_stop:(id)sender
{
  [[EmulationSessionController instance] movieStop];
}

- (IBAction)didaktik80_snap:(id)sender
{
  [[EmulationSessionController instance] didaktik80Snap];
}

- (IBAction)multiface_red_button:(id)sender
{
  [[EmulationSessionController instance] multifaceRedButton];
}

- (IBAction)quit:(id)sender
{
  /* The emulator window owns confirmation and the pending media check.
     Closing the debugger instead would continue execution. */
  [window performClose:self];
  [self releaseCmdKeys:@"q" withCode:QZ_q];
}

- (IBAction)hide:(id)sender
{
  [NSApp hide:self];
  [self releaseCmdKeys:@"h" withCode:QZ_h];
}

- (IBAction)help:(id)sender
{
  if( !settings_current.full_screen ) {
    [NSApp showHelp:self];
  }
  [self releaseCmdKeys:@"?" withCode:QZ_SLASH];
}

- (IBAction)checkForUpdates:(id)sender
{
  [sparkleUpdaterController checkForUpdates:sender];
}

- (IBAction)cocoa_break:(id)sender
{
  /* Arm the stop before releasing only the user's explicit pause. */
  [[EmulationSessionController instance] cocoaBreak];
  if( paused ) [self pause:sender];
}

- (IBAction)showRollbackPane:(id)sender
{
  if( !settings_current.full_screen ) {
    if( !rollbackController ) {
      rollbackController = [[RollbackController alloc] init];
    }
    [rollbackController showWindow:self];
  }
}

- (IBAction)showTapeBrowserPane:(id)sender
{
  if( !settings_current.full_screen ) {
    if( !tapeBrowserController ) {
      tapeBrowserController = [[TapeBrowserController alloc] init];
    }
    [tapeBrowserController showWindow:self];
  }
}

- (IBAction)showKeyboardPane:(id)sender
{
  if( !settings_current.full_screen ) {
    if( !settings_current.full_screen ) {
      if( !keyboardController ) {
        keyboardController = [[KeyboardController alloc] init];
      }
      [keyboardController showCloseWindow:self];
    }
  }
  [self releaseCmdKeys:@"k" withCode:QZ_k];
}

- (IBAction)showLoadBinaryPane:(id)sender
{
  if( !settings_current.full_screen ) {
    if( !loadBinaryController ) {
      loadBinaryController = [[LoadBinaryController alloc] init];
    }

    [loadBinaryController showWindow:self];
  }
}

- (IBAction)showSaveBinaryPane:(id)sender
{
  if( !settings_current.full_screen ) {
    if( !saveBinaryController ) {
      saveBinaryController = [[SaveBinaryController alloc] init];
    }
    [saveBinaryController showWindow:self];
  }
}

- (IBAction)showPokeFinderPane:(id)sender
{
  if( !settings_current.full_screen ) {
    if( !pokeFinderController ) {
      pokeFinderController = [[PokeFinderController alloc] init];
    }
    [pokeFinderController showWindow:self];
  }
}

- (IBAction)showPokeMemoryPane:(id)sender
{
  if( !settings_current.full_screen ) {
    if( !pokeMemoryController ) {
      pokeMemoryController = [[PokeMemoryController alloc] init];
    }
    [pokeMemoryController showWindow:self];
  }
}

- (IBAction)showMemoryBrowserPane:(id)sender
{
  if( !settings_current.full_screen ) {
    if( !memoryBrowserController ) {
      memoryBrowserController = [[MemoryBrowserController alloc] init];
    }
  }
  [memoryBrowserController showWindow:self];
}

- (IBAction)showPreferencesPane:(id)sender;
{
  if( !settings_current.full_screen ) {
    if( !preferencesController ) {
      preferencesController = [[PreferencesController alloc] init];
    }
    [preferencesController showWindow:self];
  }
  [self releaseCmdKeys:@"." withCode:QZ_PERIOD];
}

- (IBAction)saveFileTypeClicked:(id)sender;
{
  [sPanel setAllowedFileTypes:@[[saveFileType titleOfSelectedItem]]];
}

- savePanelAccessoryView
{
  if (savePanelAccessoryView == nil) {
    [NSBundle loadNibNamed:@"SavePanelAccessoryView.nib" owner:self];
    [savePanelAccessoryView retain];
  }
  return savePanelAccessoryView;
}

@synthesize saveFileType;

- (IBAction)resetUserDefaults:(id)sender
{
  int error;

  error = NSRunAlertPanel(@"Are you sure you want to reset all your preferences to the default settings?", @"Fuse will change all custom settings to the values set when the program was first installed.", @"Cancel", @"OK", nil);

  if( error != NSAlertAlternateReturn ) return;

  [[EmulationSessionController instance] settingsResetDefaults];
}

- (void)dealloc
{
  [NSObject cancelPreviousPerformRequestsWithTarget:self
                                           selector:@selector(startSparkleUpdater)
                                             object:nil];
  [tapeBrowserController release];
  [keyboardController release];
  [saveBinaryController release];
  [loadBinaryController release];
  [pokeFinderController release];
  [preferencesController release];
  [rollbackController release];
  [sparkleUpdaterController release];
  [hostLaunchFiles release];
  [hostLaunchReady release];
  [savePanelAccessoryView release];
  [super dealloc];
}

/*------------------------------------------------------------------------------
 *  releaseCmdKeys - This method fixes an issue when modal windows are used with
 *    the Mac OSX version of the SDL library.
 *    As the SDL normally captures all keystrokes, but we need to type in some
 *    Mac windows, all of the control menu windows run in modal mode.  However,
 *    when this happens, the release of the command key and the shortcut key
 *    are not sent to SDL.  We have to manually cause these events to happen
 *    to keep the SDL library in a sane state, otherwise only every other
 *    shortcut keypress will work.
 *-----------------------------------------------------------------------------*/
- (void) releaseCmdKeys:(NSString *)character withCode:(int)keyCode
{
    NSEvent *event1, *event2;
    NSPoint point = { 0, 0 };
    NSInteger windowNumber = [[NSApp keyWindow] windowNumber];

    event1 = [NSEvent keyEventWithType:NSKeyUp location:point modifierFlags:0
                timestamp:0 windowNumber:windowNumber context:nil characters:character
                charactersIgnoringModifiers:character isARepeat:NO
                keyCode:keyCode];
    [NSApp postEvent:event1 atStart:NO];

    event2 = [NSEvent keyEventWithType:NSFlagsChanged location:point
                modifierFlags:0 timestamp:0 windowNumber:windowNumber context:nil
                characters:nil charactersIgnoringModifiers:nil isARepeat:NO
                keyCode:0];
    [NSApp postEvent:event2 atStart:NO];
}

/*------------------------------------------------------------------------------
 *  releaseKey - This method fixes an issue when modal windows are used with
 *    the Mac OSX version of the SDL library.
 *    As the SDL normally captures all keystrokes, but we need to type in some
 *    Mac windows, all of the control menu windows run in modal mode.  However,
 *    when this happens, the release of function key which started the process
 *    is not sent to SDL.  We have to manually cause these events to happen
 *    to keep the SDL library in a sane state, otherwise only everyother shortcut
 *    keypress will work.
 *-----------------------------------------------------------------------------*/
- (void) releaseKey:(int)keyCode
{
  NSEvent *event1;
  NSPoint point = { 0, 0 };

  event1 = [NSEvent keyEventWithType:NSKeyUp location:point modifierFlags:0
              timestamp:0 windowNumber:0 context:nil characters:@" "
              charactersIgnoringModifiers:@" " isARepeat:NO keyCode:keyCode];
  [NSApp postEvent:event1 atStart:NO];
}

- (void)ui_menu_activate_media_cartridge:(NSNumber*)active
{
  [cartridge setEnabled:[active boolValue]];
}

- (void)ui_menu_activate_media_cartridge_dock:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_cartridge_dock_eject:(NSNumber*)active
{
  dockEject = [active boolValue];
}

- (void)ui_menu_activate_media_cartridge_if2:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_cartridge_if2_eject:(NSNumber*)active
{
  if2Eject = [active boolValue];
}

- (void)ui_menu_activate_media_disk:(NSNumber*)active
{
  [diskA setEnabled:[active boolValue]];
  [diskB setEnabled:[active boolValue]];
}

- (void)ui_menu_activate_media_disk_plus3:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_disk_plus3_a_eject:(NSNumber*)active
{
  diskPlus3EjectA = [active boolValue];
}

- (void)ui_menu_activate_media_disk_a_flip
{
  bool newValue = NO;

  if( !machine_current ) {
  } else if( machine_current->capabilities &
               LIBSPECTRUM_MACHINE_CAPABILITY_PLUS3_DISK ) {
    newValue = diskPlus3FlipA;
  } else if( is_beta_active() ) {
    newValue = diskTrDosFlipA;
  } else if( periph_is_active( PERIPH_TYPE_OPUS ) ) {
    newValue = diskOpusFlipA;
  } else if( periph_is_active( PERIPH_TYPE_DISCIPLE ) ) {
    newValue = diskDiscipleFlipA;
  } else if( periph_is_active( PERIPH_TYPE_DIDAKTIK80 ) ) {
    newValue = diskDidaktikFlipA;
  } else {
    newValue = diskPlusDFlipA;
  }

  [diskFlipA setState:!newValue];
}

- (void)ui_menu_activate_media_disk_b_flip
{
  bool newValue = NO;

  if( !machine_current ) {
  } else if( machine_current->capabilities &
               LIBSPECTRUM_MACHINE_CAPABILITY_PLUS3_DISK ) {
    newValue = diskPlus3FlipB;
  } else if( is_beta_active() ) {
    newValue = diskTrDosFlipB;
  } else if( periph_is_active( PERIPH_TYPE_OPUS ) ) {
    newValue = diskOpusFlipB;
  } else if( periph_is_active( PERIPH_TYPE_DISCIPLE ) ) {
    newValue = diskDiscipleFlipB;
  } else if( periph_is_active( PERIPH_TYPE_DIDAKTIK80 ) ) {
    newValue = diskDidaktikFlipB;
  } else {
    newValue = diskPlusDFlipB;
  }

  [diskFlipB setState:!newValue];
}

- (void)ui_menu_activate_media_disk_a_wp_set
{
  bool newValue = NO;

  if( !machine_current ) {
  } else if( machine_current->capabilities &
               LIBSPECTRUM_MACHINE_CAPABILITY_PLUS3_DISK ) {
    newValue = diskPlus3WpA;
  } else if( is_beta_active() ) {
    newValue = diskTrDosWpA;
  } else if( periph_is_active( PERIPH_TYPE_OPUS ) ) {
    newValue = diskOpusWpA;
  } else if( periph_is_active( PERIPH_TYPE_DISCIPLE ) ) {
    newValue = diskDiscipleWpA;
  } else if( periph_is_active( PERIPH_TYPE_DIDAKTIK80 ) ) {
    newValue = diskDidaktikWpA;
  } else {
    newValue = diskPlusDWpA;
  }

  [diskWpA setState:newValue];
}

- (void)ui_menu_activate_media_disk_b_wp_set
{
  bool newValue = NO;

  if( !machine_current ) {
  } else if( machine_current->capabilities &
               LIBSPECTRUM_MACHINE_CAPABILITY_PLUS3_DISK ) {
    newValue = diskPlus3WpB;
  } else if( is_beta_active() ) {
    newValue = diskTrDosWpB;
  } else if( periph_is_active( PERIPH_TYPE_OPUS ) ) {
    newValue = diskOpusWpB;
  } else if( periph_is_active( PERIPH_TYPE_DISCIPLE ) ) {
    newValue = diskDiscipleWpB;
  } else if( periph_is_active( PERIPH_TYPE_DIDAKTIK80 ) ) {
    newValue = diskDidaktikWpB;
  } else {
    newValue = diskPlusDWpB;
  }

  [diskWpB setState:newValue];
}

- (void)ui_menu_activate_media_disk_plus3_a_flip:(NSNumber*)active
{
  diskPlus3FlipA = [active boolValue];

  [self ui_menu_activate_media_disk_a_flip];
}

- (void)ui_menu_activate_media_disk_plus3_a_wp_set:(NSNumber*)active
{
  diskPlus3WpA = [active boolValue];

  [self ui_menu_activate_media_disk_a_wp_set];
}

- (void)ui_menu_activate_media_disk_plus3_b:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_disk_plus3_b_eject:(NSNumber*)active
{
  diskPlus3EjectB = [active boolValue];
}

- (void)ui_menu_activate_media_disk_plus3_b_flip:(NSNumber*)active
{
  diskPlus3FlipB = [active boolValue];

  [self ui_menu_activate_media_disk_b_flip];
}

- (void)ui_menu_activate_media_disk_plus3_b_wp_set:(NSNumber*)active
{
  diskPlus3WpB = [active boolValue];

  [self ui_menu_activate_media_disk_b_wp_set];
}

- (void)ui_menu_activate_media_disk_beta:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_disk_beta_a:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_disk_beta_a_eject:(NSNumber*)active
{
  diskTrdosEjectA = [active boolValue];
}

- (void)ui_menu_activate_media_disk_beta_a_flip:(NSNumber*)active
{
  diskTrDosFlipA = [active boolValue]; 
  [self ui_menu_activate_media_disk_a_flip];
}

- (void)ui_menu_activate_media_disk_beta_a_wp_set:(NSNumber*)active
{
  diskTrDosWpA = [active boolValue];

  [self ui_menu_activate_media_disk_a_wp_set];
}

- (void)ui_menu_activate_media_disk_beta_b:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_disk_beta_b_eject:(NSNumber*)active
{
  diskTrdosEjectB = [active boolValue];
}

- (void)ui_menu_activate_media_disk_beta_b_flip:(NSNumber*)active
{
  diskTrDosFlipB = [active boolValue];

  [self ui_menu_activate_media_disk_b_flip];
}

- (void)ui_menu_activate_media_disk_beta_b_wp_set:(NSNumber*)active
{
  diskTrDosWpB = [active boolValue];

  [self ui_menu_activate_media_disk_b_wp_set];
}

- (void)ui_menu_activate_media_disk_opus:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_disk_opus_a:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_disk_opus_a_eject:(NSNumber*)active
{
  diskOpusEjectA = [active boolValue];
}

- (void)ui_menu_activate_media_disk_opus_a_flip:(NSNumber*)active
{
  diskOpusFlipA = [active boolValue];

  [self ui_menu_activate_media_disk_a_flip];
}

- (void)ui_menu_activate_media_opus_a_wp_set:(NSNumber*)active
{
  diskOpusWpA = [active boolValue];

  [self ui_menu_activate_media_disk_a_wp_set];
}

- (void)ui_menu_activate_media_disk_opus_b:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_disk_opus_b_eject:(NSNumber*)active
{
  diskOpusEjectB = [active boolValue];
}

- (void)ui_menu_activate_media_disk_opus_b_flip:(NSNumber*)active
{
  diskOpusFlipB = [active boolValue];

  [self ui_menu_activate_media_disk_b_flip];
}

- (void)ui_menu_activate_media_opus_b_wp_set:(NSNumber*)active
{
  diskOpusWpB = [active boolValue];

  [self ui_menu_activate_media_disk_b_wp_set];
}

- (void)ui_menu_activate_media_disk_plusd:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_disk_plusd_a:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_disk_plusd_a_eject:(NSNumber*)active
{
  diskPlusDEjectA = [active boolValue];
}

- (void)ui_menu_activate_media_disk_plusd_a_flip:(NSNumber*)active
{
  diskPlusDFlipA = [active boolValue];

  [self ui_menu_activate_media_disk_a_flip];
}

- (void)ui_menu_activate_media_plusd_a_wp_set:(NSNumber*)active
{
  diskPlusDWpA = [active boolValue];

  [self ui_menu_activate_media_disk_a_wp_set];
}

- (void)ui_menu_activate_media_disk_plusd_b:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_disk_plusd_b_eject:(NSNumber*)active
{
  diskPlusDEjectB = [active boolValue];
}

- (void)ui_menu_activate_media_disk_plusd_b_flip:(NSNumber*)active
{
  diskPlusDFlipB = [active boolValue];

  [self ui_menu_activate_media_disk_b_flip];
}

- (void)ui_menu_activate_media_plusd_b_wp_set:(NSNumber*)active
{
  diskPlusDWpB = [active boolValue];

  [self ui_menu_activate_media_disk_b_wp_set];
}

- (void)ui_menu_activate_media_disk_disciple:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_disk_disciple_a:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_disk_disciple_a_eject:(NSNumber*)active
{
  diskDiscipleEjectA = [active boolValue];
}

- (void)ui_menu_activate_media_disk_disciple_a_flip:(NSNumber*)active
{
  diskDiscipleFlipA = [active boolValue];

  [self ui_menu_activate_media_disk_a_flip];
}

- (void)ui_menu_activate_media_disciple_a_wp_set:(NSNumber*)active
{
  diskDiscipleWpA = [active boolValue];

  [self ui_menu_activate_media_disk_a_wp_set];
}

- (void)ui_menu_activate_media_disk_disciple_b:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_disk_disciple_b_eject:(NSNumber*)active
{
  diskDiscipleEjectB = [active boolValue];
}

- (void)ui_menu_activate_media_disk_disciple_b_flip:(NSNumber*)active
{
  diskDiscipleFlipB = [active boolValue];

  [self ui_menu_activate_media_disk_b_flip];
}

- (void)ui_menu_activate_media_disciple_b_wp_set:(NSNumber*)active
{
  diskDiscipleWpB = [active boolValue];

  [self ui_menu_activate_media_disk_b_wp_set];
}

- (void)ui_menu_activate_media_disk_didaktik:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_disk_didaktik_a:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_disk_didaktik_a_eject:(NSNumber*)active
{
  diskDidaktikEjectA = [active boolValue];
}

- (void)ui_menu_activate_media_disk_didaktik_a_flip:(NSNumber*)active
{
  diskDidaktikFlipA = [active boolValue];
  
  [self ui_menu_activate_media_disk_a_flip];
}

- (void)ui_menu_activate_media_didaktik_a_wp_set:(NSNumber*)active
{
  diskDidaktikWpA = [active boolValue];
  
  [self ui_menu_activate_media_disk_a_wp_set];
}

- (void)ui_menu_activate_media_disk_didaktik_b:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_disk_didaktik_b_eject:(NSNumber*)active
{
  diskDidaktikEjectB = [active boolValue];
}

- (void)ui_menu_activate_media_disk_didaktik_b_flip:(NSNumber*)active
{
  diskDidaktikFlipB = [active boolValue];
  
  [self ui_menu_activate_media_disk_b_flip];
}

- (void)ui_menu_activate_media_didaktik_b_wp_set:(NSNumber*)active
{
  diskDidaktikWpB = [active boolValue];
  
  [self ui_menu_activate_media_disk_b_wp_set];
}

- (void)ui_menu_activate_media_ide:(NSNumber*)active
{
  [ideMaster setEnabled:[active boolValue]];
  [ideSlave setEnabled:NO];
  if( settings_current.simpleide_active || settings_current.zxatasp_active ||
      settings_current.divide_enabled )
    [ideSlave setEnabled:[active boolValue]];
}

- (void)ui_menu_activate_media_ide_divide:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_ide_divide_master_eject:(NSNumber*)active
{
  ideDivideEjectMaster = [active boolValue];
}

- (void)ui_menu_activate_media_ide_divide_slave_eject:(NSNumber*)active
{
  ideDivideEjectSlave = [active boolValue];
}

- (void)ui_menu_activate_media_ide_simple8bit:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_ide_simple8bit_master_eject:(NSNumber*)active
{
  ideSimple8BitEjectMaster = [active boolValue];
}

- (void)ui_menu_activate_media_ide_simple8bit_slave_eject:(NSNumber*)active
{
  ideSimple8BitEjectSlave = [active boolValue];
}

- (void)ui_menu_activate_media_ide_zxatasp:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_ide_zxatasp_master_eject:(NSNumber*)active
{
  ideZxataspEjectMaster = [active boolValue];
}

- (void)ui_menu_activate_media_ide_zxatasp_slave_eject:(NSNumber*)active
{
  ideZxataspEjectSlave = [active boolValue];
}

- (void)ui_menu_activate_media_ide_zxcf:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_ide_zxcf_eject:(NSNumber*)active
{
  ideZxcfEject = [active boolValue];
}

- (void)ui_menu_activate_media_ide_divmmc:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_ide_divmmc_eject:(NSNumber*)active
{
  ideDivmmcEject = [active boolValue];
}

- (void)ui_menu_activate_media_ide_zxmmc:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_ide_zxmmc_eject:(NSNumber*)active
{
  ideZxmmcEject = [active boolValue];
}

- (void)ui_menu_activate_media_if1:(NSNumber*)active
{
  [mdr1 setEnabled:[active boolValue]];
  [mdr2 setEnabled:[active boolValue]];
}

- (void)ui_menu_activate_media_if1_m1_eject:(NSNumber*)active
{
  if1M1Eject = [active boolValue];
}

- (void)ui_menu_activate_media_if1_m1_wp_set:(NSNumber*)active
{
  [if1Wp1 setState:[active boolValue] == YES ? NSOffState : NSOnState];
}

- (void)ui_menu_activate_media_if1_m2_eject:(NSNumber*)active
{
  if1M2Eject = [active boolValue];
}

- (void)ui_menu_activate_media_if1_m2_wp_set:(NSNumber*)active
{
  [if1Wp2 setState:[active boolValue] == YES ? NSOffState : NSOnState];
}

- (void)ui_menu_activate_media_if1_m3_eject:(NSNumber*)active
{
  if1M3Eject = [active boolValue];
}

- (void)ui_menu_activate_media_if1_m3_wp_set:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_if1_m4_eject:(NSNumber*)active
{
  if1M4Eject = [active boolValue];
}

- (void)ui_menu_activate_media_if1_m4_wp_set:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_if1_m5_eject:(NSNumber*)active
{
  if1M5Eject = [active boolValue];
}

- (void)ui_menu_activate_media_if1_m5_wp_set:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_if1_m6_eject:(NSNumber*)active
{
  if1M6Eject = [active boolValue];
}

- (void)ui_menu_activate_media_if1_m6_wp_set:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_if1_m7_eject:(NSNumber*)active
{
  if1M7Eject = [active boolValue];
}

- (void)ui_menu_activate_media_if1_m7_wp_set:(NSNumber*)active
{
}

- (void)ui_menu_activate_media_if1_m8_eject:(NSNumber*)active
{
  if1M8Eject = [active boolValue];
}

- (void)ui_menu_activate_media_if1_m8_wp_set:(NSNumber*)active
{
}

- (void)ui_menu_activate_recording:(NSNumber*)active
{
  record = recordFromSnapshot = play = ![active boolValue];
  stop = [active boolValue];
}

- (void)ui_menu_activate_movie_recording:(NSNumber*)active
{
  movieRecord = movieRecordFromSnapshot = ![active boolValue];
  movieStop = [active boolValue];
}

- (void)ui_menu_activate_movie_pause:(NSNumber*)active
{
  moviePause = [active boolValue];
}
                   
- (void)ui_menu_activate_recording_rollback:(NSNumber*)active
{
  insert_snap = rollback = rollback_to = [active boolValue];
}

- (void)ui_menu_activate_ay_logging:(NSNumber*)active
{
  recordPsg = ![active boolValue];
  stopPsg = [active boolValue];
}

- (void)ui_menu_activate_machine_profiler:(NSNumber*)active
{
  profileStart = ![active boolValue];
  profileStop = [active boolValue];
}

- (void)ui_menu_activate_tape_record:(NSNumber*)active
{
  playTape = ![active boolValue];
  [tapeRecord setTitle:[active boolValue] == NO ? @"Record" :
                                                  @"Stop Recording"];
}

- (void)ui_menu_activate_didaktik80_snap:(NSNumber*)active
{
  didaktik80Snap = [active boolValue];
}

- (void)ui_menu_activate_multiface:(NSNumber*)active
{
  multiface = [active boolValue];
}

- (BOOL)validateMenuItem:(NSMenuItem*)menuItem
{
  if( [menuItem action] == @selector( checkForUpdates: ) ) {
    if( !sparkleUpdaterController ) return NO;

    return [sparkleUpdaterController.updater canCheckForUpdates] ? YES : NO;
  }

  switch( [menuItem tag] ) {
  case 1:
    return recordPsg == 0 ? NO : YES;
    break;
  case 2:
    return dockEject == 0 ? NO : YES;
    break;
  case 3:
    return stopPsg == 0 ? NO : YES;
    break;
  case 6:
    return record == 0 ? NO : YES;
    break;
  case 7:
    return recordFromSnapshot == 0 ? NO : YES;
    break;
  case 8:
    return play == 0 ? NO : YES;
    break;
  case 9:
    return stop == 0 ? NO : YES;
    break;
  case 12:
    return if2Eject == 0 ? NO : YES;
    break;
  case 17:
    return insert_snap == 0 ? NO : YES;
    break;
  case 18:
    return rollback == 0 ? NO : YES;
    break;
  case 19:
    return rollback_to == 0 ? NO : YES;
    break;
  case 51:
  case 61:
    return ideSimple8BitEjectMaster || ideZxataspEjectMaster || ideZxcfEject ||
      ideDivideEjectMaster || ideZxmmcEject || ideDivmmcEject ? YES : NO;
    break;
  case 52:
  case 62:
    return ideSimple8BitEjectSlave || ideZxataspEjectSlave ||
      ideDivideEjectSlave ? YES : NO;
    break;
  case 70:
    return profileStart == 0 ? NO : YES;
    break;
  case 71:
    return profileStop == 0 ? NO : YES;
    break;
  case 72:
  case 73:
  case 74:
  case 75:
  case 76:
    return playTape == 0 ? NO : YES;
    break;
  case 32:
  case 33:
  case 34:
  case 35:
    return if1M1Eject == 0 ? NO : YES;
    break;
  case 82:
  case 83:
  case 84:
  case 85:
    return if1M2Eject == 0 ? NO : YES;
    break;
  case 92:
  case 93:
  case 94:
    return if1M3Eject == 0 ? NO : YES;
    break;
  case 102:
  case 103:
  case 104:
    return if1M4Eject == 0 ? NO : YES;
    break;
  case 112:
  case 113:
  case 114:
    return if1M5Eject == 0 ? NO : YES;
    break;
  case 122:
  case 123:
  case 124:
    return if1M6Eject == 0 ? NO : YES;
    break;
  case 132:
  case 133:
  case 134:
    return if1M7Eject == 0 ? NO : YES;
    break;
  case 142:
  case 143:
  case 144:
    return if1M8Eject == 0 ? NO : YES;
    break;
  case 150:
  case 151:
  case 152:
  case 153:
  case 154:
    return diskPlus3EjectA || diskTrdosEjectA || diskOpusEjectA ||
      diskPlusDEjectA || diskDiscipleEjectA || diskDidaktikEjectA ? YES : NO;
    break;
  case 160:
  case 161:
  case 162:
  case 163:
  case 164:
    return diskPlus3EjectB || diskTrdosEjectB || diskOpusEjectB ||
      diskPlusDEjectB || diskDiscipleEjectB || diskDidaktikEjectB ? YES : NO;
    break;
  case 170:
    return movieRecord == 0 ? NO : YES;
    break;
  case 171:
    return movieRecordFromSnapshot == 0 ? NO : YES;
    break;
  case 172:
    return moviePause == 0 ? NO : YES;
    break;
  case 173:
    return movieStop == 0 ? NO : YES;
    break;
  case 174:
    return didaktik80Snap == 0 ? NO : YES;
    break;
  case 175:
    return multiface == 0 ? NO : YES;
    break;
  default:
    return YES;
  }
}

- (void)openFile:(const char *)filename
{
  char *snapshot;
  utils_file file; libspectrum_id_t type;
  libspectrum_class_t lsclass;
  libspectrum_error libspec_error;
  libspectrum_snap* snap;

  if( !filename ) return;

  /* A deferred Finder item can disappear while a dialog is open. Let the
     normal file diagnostics report it and continue the remaining batch. */
  if( utils_read_file( filename, &file ) ||
      libspectrum_identify_file( &type, filename, file.buffer, file.length ) ||
      libspectrum_identify_class( &lsclass, type ) ) {
    utils_close_file( &file );
    return;
  }

  if( lsclass != LIBSPECTRUM_CLASS_RECORDING ) {
    utils_close_file( &file );
    [[EmulationSessionController instance] openFile:filename];
    return;
  }

  if( rzx_playback || rzx_recording ) {
    utils_close_file( &file );
    return;
  }

  rzx = libspectrum_rzx_alloc();

  libspec_error = libspectrum_rzx_read( rzx, file.buffer, file.length );
  utils_close_file( &file );
  if( libspec_error != LIBSPECTRUM_ERROR_NONE ) {
    libspectrum_rzx_free( rzx );
    rzx = NULL;
    return;
  }

  snap = rzx_get_initial_snapshot();
  if( !snap ) {
    /* We need to load an external snapshot. */
    snapshot = cocoaui_openpanel_get_filename( @"Load Replay Snapshot",
                                               snapFileTypes );
    if( !snapshot ) {
      libspectrum_rzx_free( rzx );
      rzx = NULL;
      return;
    }

    [[EmulationSessionController instance] snapOpen:snapshot];

    free( snapshot );
  }

  [self addRecentSnapshot:filename];

  libspectrum_rzx_free( rzx );
  rzx = NULL;

  [[EmulationSessionController instance] rzxStartPlayback:filename];

  if( rzx_playback ) ui_menu_activate( UI_MENU_ITEM_RECORDING, 1 );
}

- (void)awakeFromNib
{
  [super awakeFromNib];
  /* Restore once, after the menu outlet is connected. A Settings refresh
     must never replay an older list over files opened during this session. */
  NSArray *paths = [[NSUserDefaults standardUserDefaults] stringArrayForKey:recent_snapshots_key];
  for( NSString *path in [paths reverseObjectEnumerator] )
    [self insertRecentSnapshot:path persist:NO];
}

- (void)openRecent:(id)fileMenu
{
  NSString *file = [fileMenu representedObject];
  if( !file ) return;
  char *filename = strdup([file UTF8String]);

  if( filename == NULL ) return;
  
  [self addRecentSnapshot:filename];

  [[EmulationSessionController instance] pause];

  [self openFile:filename];

  [[EmulationSessionController instance] unpause];
  free( filename );
}

- (void)addRecentSnapshotWithString:(NSString*)file
{
  if( [[EmulationSessionController instance] isStopping] ) return;
  [self insertRecentSnapshot:file persist:YES];
}

- (void)insertRecentSnapshot:(NSString *)file persist:(BOOL)persist
{
  if( ![file hasPrefix:@"/"] || ![[NSFileManager defaultManager] fileExistsAtPath:file] ) return;

  /* Each menu item owns its full path. No parallel arrays or core settings
     need to stay in sync when a duplicate moves or an old item falls off. */
  NSInteger index = [recentSnaps indexOfItemWithRepresentedObject:file];
  if( index == 0 ) return;
  if( index > 0 ) [recentSnaps removeItemAtIndex:index];
  NSMenuItem *item = [recentSnaps insertItemWithTitle:[file lastPathComponent]
                    action:@selector(openRecent:) keyEquivalent:@"" atIndex:0];
  [item setTarget:self];
  [item setRepresentedObject:[[file copy] autorelease]];
  if( [recentSnaps numberOfItems] > recent_snapshots_limit )
    [recentSnaps removeItemAtIndex:recent_snapshots_limit];

  NSArray *paths = [[recentSnaps itemArray] valueForKey:@"representedObject"];
  NSCountedSet *names = [NSCountedSet setWithArray:[paths valueForKey:@"lastPathComponent"]];
  for( NSMenuItem *entry in [recentSnaps itemArray] ) {
    NSString *path = [entry representedObject];
    NSString *title = [path lastPathComponent];
    if( [names countForObject:title] > 1 ) {
      NSString *parent = [[path stringByDeletingLastPathComponent] stringByAbbreviatingWithTildeInPath];
      title = [NSString stringWithFormat:@"%@ - %@", title, parent];
    }
    [entry setTitle:title];
  }

  /* Open Recent is native history, independent of emulator autosave. */
  if( persist ) [[NSUserDefaults standardUserDefaults] setObject:paths forKey:recent_snapshots_key];
}

- (void)addRecentSnapshot:(const char *)filename
{
  [self addRecentSnapshotWithString:@(filename)];
}

- (void)clearRecentSnapshots
{
  [recentSnaps removeAllItems];
  [[NSUserDefaults standardUserDefaults] removeObjectForKey:recent_snapshots_key];
}

- (void)setTitle:(NSString*)title
{
  [window setTitle:title];
}

- (void)newDisk:(int)drive
{
  [[EmulationSessionController instance] pause];
  [[EmulationSessionController instance] diskInsertNew:drive];
  [[EmulationSessionController instance] unpause];
}

- (void)openDisk:(int)drive
{
  char *filename = NULL;
  NSArray *fileTypes;
  NSString *message;
  ui_media_drive_info_t *drive_info = NULL;

  [[EmulationSessionController instance] pause];
 
  if( machine_current->capabilities &
               LIBSPECTRUM_MACHINE_CAPABILITY_PLUS3_DISK ) {
    fileTypes = plus3FileTypes;
  } else if( is_beta_active() ) {
    fileTypes = betaFileTypes;
  } else if( periph_is_active( PERIPH_TYPE_OPUS ) ) {
    fileTypes = opusFileTypes;
  } else if( periph_is_active( PERIPH_TYPE_DIDAKTIK80 ) ) {
    fileTypes = didaktikFileTypes;
  } else {
    fileTypes = plusdFileTypes;
  }

  drive_info = cocoaui_find_disk_drive( drive );
  if( !drive_info ) {
    [[EmulationSessionController instance] unpause];
    return;
  }
  message = [NSString stringWithFormat:@"Insert %s", drive_info->name];

  filename = cocoaui_openpanel_get_filename( message, fileTypes );

  if( !filename ) { [[EmulationSessionController instance] unpause]; return; }

  [self addRecentSnapshot:filename];

  [[EmulationSessionController instance] diskInsert:filename inDrive:drive];

  free( filename );

  [[EmulationSessionController instance] unpause];
}

- (void)setDiskState:(NSNumber*)state
{
}

- (void)setTapeState:(NSNumber*)state
{
  [tapePlay setTitle:[state unsignedCharValue] == UI_STATUSBAR_STATE_ACTIVE ? @"Pause" : @"Play"];
}

- (void)setMdrState:(NSNumber*)state
{
}

- (void)setPauseState
{
  [pause setTitle:paused ? @"Resume" : @"Pause"];
}

- (void)showAlertPanel:(NSString*)message
{
  NSRunAlertPanel(@"Fuse - Info", message, nil, nil, nil);
}

- (void)showCriticalAlertPanel:(NSString*)message
{
  NSRunCriticalAlertPanel(@"Fuse - Error", message, nil, nil, nil);
}

-(ui_confirm_save_t) confirmSave:(NSString*)theMessage
{
  int result;

  ui_confirm_save_t confirm;

  if( !settings_current.confirm_actions ) return UI_CONFIRM_SAVE_DONTSAVE;

  [[EmulationSessionController instance] pause];

  if( ui_mouse_grabbed ) ui_mouse_grabbed = ui_mouse_release( 1 );

  result = NSRunAlertPanel(@"Confirm", theMessage, @"Save",
                           @"Don't Save", @"Cancel");

  switch( result ) {
  case NSAlertDefaultReturn:
    confirm = UI_CONFIRM_SAVE_SAVE;
    break;
  case NSAlertAlternateReturn:
    confirm = UI_CONFIRM_SAVE_DONTSAVE;
    break;
  case NSAlertOtherReturn:
  default:
    confirm = UI_CONFIRM_SAVE_CANCEL;
  }

  [[EmulationSessionController instance] unpause];

  return confirm;
}

-(int) confirm:(NSString*)theMessage
{
  return cocoaui_confirm( [theMessage UTF8String] );
}

-(int) tapeWrite
{
  char *filename = NULL;
  int error;

  [[EmulationSessionController instance] pause];

  filename = cocoaui_savepanel_get_filename( @"Write Tape As", @[@"tzx", @"tap", @"pzx", @"csw"] );

  if( !filename ) { [[EmulationSessionController instance] unpause]; return 1; }

  /* We will be calling this from the main thread while the emulator is
     paused */
  error = tape_write( filename );

  if( !error ) [self addRecentSnapshotWithString:@(filename)];

  free( filename );

  [[EmulationSessionController instance] unpause];

  return error;
}

-(int) diskWrite:(int)which saveAs:(bool)saveas
{
  char *filename = NULL;
  NSArray *fileTypes;
  int err;
  ui_media_drive_info_t *drive_info = NULL;
  
  [[EmulationSessionController instance] pause];
  
  if( machine_current->capabilities &
               LIBSPECTRUM_MACHINE_CAPABILITY_PLUS3_DISK ) {
    fileTypes = @[@"dsk"];
  } else if( is_beta_active() ) {
    fileTypes = @[@"trd", @"scl", @"udi", @"fdi"];
  } else if( periph_is_active( PERIPH_TYPE_DIDAKTIK80 ) ) {
    fileTypes = @[@"d40", @"d80"];
  } else if( periph_is_active( PERIPH_TYPE_OPUS ) ) {
    fileTypes = @[@"opd", @"opu", @"dsk"];
  } else {
    fileTypes = @[@"mgt", @"img"];
  }
  
  drive_info = cocoaui_find_disk_drive( which );
  if( !drive_info )  { [[EmulationSessionController instance] unpause]; return 1; }

  if( drive_info->fdd->disk.filename == NULL )
    saveas = YES;
  
  if( saveas == YES ) {
    NSString *title = [NSString stringWithFormat:@"Write %s As", drive_info->name];
    filename = cocoaui_savepanel_get_filename( title, fileTypes );
    
    if( !filename ) { [[EmulationSessionController instance] unpause]; return 1; }
  }
  
  /* We will be calling this from the Emulator thread */
  err = ui_media_drive_save_with_filename( drive_info, filename );
  
  /* The disk owns its filename copy. Only release the chooser allocation,
     and do not add failed saves to recent files. */
  if( !err && drive_info->fdd->disk.filename )
    [self addRecentSnapshotWithString:@(drive_info->fdd->disk.filename)];

  if( saveas == YES ) free( filename );
  
  [[EmulationSessionController instance] unpause];
  
  return err;
}

-(int) if1MdrWrite:(int)which saveAs:(bool)saveas
{
  int err;
  char *filename = NULL;

  [[EmulationSessionController instance] pause];

  if( saveas == YES ) {
    NSString *title = [NSString stringWithFormat:@"Write Microdrive Cartridge %i As", which];
    filename = cocoaui_savepanel_get_filename( title, @[@"mdr"] );

    if( !filename ) { [[EmulationSessionController instance] unpause]; return 1; }
  }

  /* We will be calling this from the main thread with emulator paused */
  err = if1_mdr_write( which, filename );

  if( !err && filename ) [self addRecentSnapshotWithString:@(filename)];

  if( saveas == YES ) free( filename );

  [[EmulationSessionController instance] unpause];

  return err;
}

-(ui_confirm_joystick_t) confirmJoystick:(libspectrum_joystick)type inputs:(int)theInputs
{
  if( !settings_current.joy_prompt ) return UI_CONFIRM_JOYSTICK_NONE;
  if( ui_mouse_grabbed ) ui_mouse_grabbed = ui_mouse_release( 1 );
  [[EmulationSessionController instance] pause];
  ui_confirm_joystick_t confirm = [self chooseSnapshotJoystick:@(libspectrum_joystick_name( type ))
                                                       inputs:theInputs];
  [[EmulationSessionController instance] unpause];
  return confirm;
}

/* A host question already parks execution. These presenters must not send
   synchronous pause or settings requests back to the worker. */
- (NSString *)chooseMediaSavePath:(NSString *)title types:(NSArray *)types
{
  char *filename = cocoaui_savepanel_get_filename( title, types );
  if( !filename ) return nil;
  NSString *path = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:filename
                                                                            length:strlen( filename )];
  free( filename );
  return path;
}

- (NSString *)chooseReplaySnapshot
{
  char *filename = cocoaui_openpanel_get_filename( @"Load Replay Snapshot", snapFileTypes );
  if( !filename ) return nil;
  NSString *path = [[NSFileManager defaultManager] stringWithFileSystemRepresentation:filename
                                                                            length:strlen( filename )];
  free( filename );
  return path;
}

- (ui_confirm_joystick_t)chooseSnapshotJoystick:(NSString *)name inputs:(int)theInputs
{
  NSAlert *alert = [[NSAlert alloc] init];
  [alert addButtonWithTitle:@"None"];
  [alert addButtonWithTitle:@"Joystick 2"];
  [alert addButtonWithTitle:@"Joystick 1"];
  [alert addButtonWithTitle:@"Keyboard"];
	
  [alert setMessageText:@"Configure joystick"];
  NSMutableArray *connections = [NSMutableArray array];
  if( theInputs & LIBSPECTRUM_JOYSTICK_INPUT_KEYBOARD ) [connections addObject:@"the keyboard"];
  if( theInputs & LIBSPECTRUM_JOYSTICK_INPUT_JOYSTICK_1 ) [connections addObject:@"joystick 1"];
  if( theInputs & LIBSPECTRUM_JOYSTICK_INPUT_JOYSTICK_2 ) [connections addObject:@"joystick 2"];
  NSString *source = connections.count ? [@" connected to " stringByAppendingString:
    [NSListFormatter localizedStringByJoiningStrings:connections]] : @"";
  alert.informativeText = [NSString stringWithFormat:
    @"This snapshot uses a %@ joystick%@. Which input should Fuse connect it to?", name, source];
  [alert setAlertStyle:NSWarningAlertStyle];

  ui_confirm_joystick_t confirm = UI_CONFIRM_JOYSTICK_NONE;

  switch( [alert runModal] ) {
  case NSAlertFirstButtonReturn:
    confirm = UI_CONFIRM_JOYSTICK_NONE;
    break;
  case NSAlertSecondButtonReturn:
    confirm = UI_CONFIRM_JOYSTICK_JOYSTICK_2;
    break;
  case NSAlertThirdButtonReturn:
    confirm = UI_CONFIRM_JOYSTICK_JOYSTICK_1;
    break;
  case NSAlertThirdButtonReturn+1:
    confirm = UI_CONFIRM_JOYSTICK_KEYBOARD;
    break;
  } 

  [alert release];
  return confirm;
}

- (void)startSparkleUpdater
{
  if( !sparkleUpdaterController || sparkleUpdaterStarted ) return;

  /* Delay Sparkle until the app has finished becoming active. Starting it
     during launch can hang while Sparkle presents its UI. */
  sparkleUpdaterStarted = YES;
  [sparkleUpdaterController startUpdater];
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification
{
  applicationLaunched = YES;
  if( hostLaunchReady ) {
    void (^receive)(NSArray *) = hostLaunchReady;
    hostLaunchReady = nil;
    receive( [self takeHostLaunchFilesEndingCapture:NO] );
    [receive release];
  }
  if( sparkleUpdaterController && [NSApp isActive] ) {
    [self performSelector:@selector(startSparkleUpdater)
               withObject:nil
               afterDelay:sparkle_updater_start_delay];
  }
}

- (void)applicationDidBecomeActive:(NSNotification *)notification
{
  if( !sparkleUpdaterController || sparkleUpdaterStarted ) return;

  [NSObject cancelPreviousPerformRequestsWithTarget:self
                                           selector:@selector(startSparkleUpdater)
                                             object:nil];
  [self performSelector:@selector(startSparkleUpdater)
             withObject:nil
             afterDelay:sparkle_updater_start_delay];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)theApplication
{
  return YES;
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)application
{
  EmulationSessionController *session = [EmulationSessionController instance];

  if( [session isEmulatorRunning] ) {
    [session deferTermination];
    /* The emulator may be waiting for the debugger's modal callback to
       return before it can process the stop request. */
    if( [NSApp modalWindow] == [[DebuggerController singleton] window] ) {
      [[NSApp modalWindow] orderOut:nil];
      [NSApp abortModal];
    }
    return NSTerminateLater;
  }
  return NSTerminateNow;
}

- (void)applicationWillTerminate:(NSNotification *)notification
{
  int exit_code = debugger_get_exit_code();

  /* A non-zero debugger exit status must be passed to the process. The
     termination gate above ensures fuse_end() has finished first. */
  if( exit_code ) exit( exit_code );
}

- (void)beginHostLaunch
{
  NSAssert( [NSThread isMainThread], @"Launch files belong to AppKit" );
  if( !hostLaunchFiles ) hostLaunchFiles = [[NSMutableArray alloc] init];
}

- (void)whenHostLaunchReady:(void (^)(NSArray<NSString *> *files))receive
{
  NSAssert( [NSThread isMainThread] && !hostLaunchReady, @"One startup handoff per launch" );
  if( applicationLaunched ) receive( [self takeHostLaunchFilesEndingCapture:NO] );
  else hostLaunchReady = [receive copy];
}

- (void)finishHostLaunch
{
  /* End capture before opening anything: these are ordinary user opens,
     not replacements for files already processed by the launch worker. */
  NSArray *late = [self takeHostLaunchFilesEndingCapture:YES];
  EmulationSessionController *session = [EmulationSessionController instance];
  for( NSString *path in late ) {
    if( [session isStopping] ) break;
    [session pause];
    [self addRecentSnapshotWithString:path];
    [self openFile:path.fileSystemRepresentation];
    [session unpause];
  }
}

- (NSArray<NSString *> *)takeHostLaunchFilesEndingCapture:(BOOL)end
{
  NSAssert( [NSThread isMainThread], @"Launch files belong to AppKit" );
  NSArray *batch = [[hostLaunchFiles copy] autorelease];
  if( end ) {
    [hostLaunchFiles release];
    hostLaunchFiles = nil;
  } else {
    [hostLaunchFiles removeAllObjects];
  }
  return batch;
}

- (BOOL)application:(NSApplication *)theApplication openFile:(NSString *)filename
{
  char fsrep[PATH_MAX+1];
  if( !filename.length || ![filename getFileSystemRepresentation:fsrep maxLength:sizeof( fsrep )] )
    return NO;

  /* A ready display does not imply that host preparation or its media
     questions have finished. Defer identification to the owner thread. */
  if( hostLaunchFiles ) {
    [hostLaunchFiles addObject:[[filename copy] autorelease]];
    return YES;
  }

  EmulationSessionController *session = [EmulationSessionController instance];
  if( [session isStopping] ) return NO;
  [session pause];
  [self addRecentSnapshot:fsrep];
  [self openFile:fsrep];
  [session unpause];

  return YES;
}

- (void)setAcceptsMouseMovedEvents:(BOOL)flag
{
  [window setAcceptsMouseMovedEvents:flag];
}

- (void)setMouseGrabbed:(NSNumber *)grabbed
{
  if( [grabbed boolValue] ) {
    [NSCursor hide];
    [self setAcceptsMouseMovedEvents:YES];
  } else {
    [self setAcceptsMouseMovedEvents:NO];
    [NSCursor unhide];
  }
}

@end

static char*
cocoaui_openpanel_get_filename( NSString *title, NSArray *fileTypes )
{
  char buffer[PATH_MAX+1];
  char *filename = NULL;
  int result;
  NSOpenPanel *oPanel = [NSOpenPanel openPanel];

  [oPanel setTitle:title];

  [oPanel setAllowedFileTypes:fileTypes];
  result = [oPanel runModal];
  if (result == NSOKButton) {
    NSArray *filesToOpen = [oPanel URLs];
    NSString *aFile = [[filesToOpen objectAtIndex:0] path];
    [aFile getFileSystemRepresentation:buffer maxLength:PATH_MAX];
    filename = strdup ( buffer );
  }

  return filename;
}

static char*
cocoaui_savepanel_get_filename( NSString *title, NSArray *fileTypes )
{
  char buffer[PATH_MAX+1];
  char *filename = NULL;
  int result;
  NSView *accessoryView = nil;
  sPanel = [NSSavePanel savePanel];

  [sPanel setTitle:title];
  [sPanel setAllowedFileTypes:fileTypes];
  [sPanel setCanSelectHiddenExtension:YES];

  if( [fileTypes count] > 1 ) {
    FuseController *controller = [FuseController singleton];
    accessoryView = [controller savePanelAccessoryView];
    [[controller saveFileType] removeAllItems];
    [[controller saveFileType] addItemsWithTitles:fileTypes];
  }
  [sPanel setAccessoryView:accessoryView];

  result = [sPanel runModal];
  if (result == NSOKButton) {
    NSString *oFile = [[sPanel URL] path];
    [oFile getFileSystemRepresentation:buffer maxLength:PATH_MAX];
    filename = strdup ( buffer );
  }

  return filename;
}

static void
cocoaui_disk_eject( int drive )
{
  [[EmulationSessionController instance] pause];
  [[EmulationSessionController instance] diskEject:drive];
  [[EmulationSessionController instance] unpause];
}

static void
cocoaui_disk_save( int drive, int saveas )
{
  [[EmulationSessionController instance] pause];
  [[EmulationSessionController instance] diskSave:drive saveAs:saveas];
  [[EmulationSessionController instance] unpause];
}

static void
cocoaui_disk_flip( int drive, int flip )
{
  [[EmulationSessionController instance] pause];
  [[EmulationSessionController instance] diskFlip:drive side:flip];
  [[EmulationSessionController instance] unpause];
}

static void
cocoaui_disk_write_protect( int drive, int wrprot )
{
  [[EmulationSessionController instance] pause];
  [[EmulationSessionController instance] diskWriteProtect:drive protect:wrprot];
  [[EmulationSessionController instance] unpause];
}

static void
cocoaui_mdr_eject( int drive )
{
  [[EmulationSessionController instance] pause];
  [[EmulationSessionController instance] if1MdrCartEject:drive];
  [[EmulationSessionController instance] unpause];
}

static void 
cocoaui_mdr_save( int drive, int saveas )
{
  [[EmulationSessionController instance] pause];
  [[EmulationSessionController instance] if1MdrCartSave:drive saveAs:saveas];
  [[EmulationSessionController instance] unpause];
}

/* Runs in Emulator object context */
char *
ui_get_open_filename( const char *title )
{
  return cocoaui_openpanel_get_filename( @"Load Snapshot", snapFileTypes );
}

/* Function to (de)activate specific menu items */
int
ui_menu_activate( ui_menu_item item, int active )
{
  BOOL value = active ? YES : NO;
  NSNumber* activeBool = @(value);
  SEL method = nil;

  switch( item ) {
    
  case UI_MENU_ITEM_MEDIA_CARTRIDGE:
    method = @selector(ui_menu_activate_media_cartridge:);
    break;
    
  case UI_MENU_ITEM_MEDIA_CARTRIDGE_DOCK:
    method = @selector(ui_menu_activate_media_cartridge_dock:);
    break;
    
  case UI_MENU_ITEM_MEDIA_CARTRIDGE_DOCK_EJECT:
    method = @selector(ui_menu_activate_media_cartridge_dock_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_CARTRIDGE_IF2:
    method = @selector(ui_menu_activate_media_cartridge_if2:);
    break;
    
  case UI_MENU_ITEM_MEDIA_CARTRIDGE_IF2_EJECT:
    method = @selector(ui_menu_activate_media_cartridge_if2_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK:
    method = @selector(ui_menu_activate_media_disk:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_PLUS3:
    break;

  case UI_MENU_ITEM_MEDIA_DISK_PLUS3_A_EJECT:
    method = @selector(ui_menu_activate_media_disk_plus3_a_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_PLUS3_A_FLIP_SET:
    method = @selector(ui_menu_activate_media_disk_plus3_a_flip:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_PLUS3_A_WP_SET:
    method = @selector(ui_menu_activate_media_disk_plus3_a_wp_set:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_PLUS3_B:
    break;

  case UI_MENU_ITEM_MEDIA_DISK_PLUS3_B_EJECT:
    method = @selector(ui_menu_activate_media_disk_plus3_b_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_PLUS3_B_FLIP_SET:
    method = @selector(ui_menu_activate_media_disk_plus3_b_flip:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_PLUS3_B_WP_SET:
    method = @selector(ui_menu_activate_media_disk_plus3_b_wp_set:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_BETA:
    method = @selector(ui_menu_activate_media_disk_beta:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_BETA_A:
    method = @selector(ui_menu_activate_media_disk_beta_a:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_BETA_A_EJECT:
    method = @selector(ui_menu_activate_media_disk_beta_a_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_BETA_A_FLIP_SET:
    method = @selector(ui_menu_activate_media_disk_beta_a_flip:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_BETA_A_WP_SET:
    method = @selector(ui_menu_activate_media_disk_beta_a_wp_set:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_BETA_B:
    method = @selector(ui_menu_activate_media_disk_beta_b:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_BETA_B_EJECT:
    method = @selector(ui_menu_activate_media_disk_beta_b_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_BETA_B_FLIP_SET:
    method = @selector(ui_menu_activate_media_disk_beta_b_flip:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_BETA_B_WP_SET:
    method = @selector(ui_menu_activate_media_disk_beta_b_wp_set:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_BETA_C:
    break;

  case UI_MENU_ITEM_MEDIA_DISK_BETA_C_EJECT:
    break;

  case UI_MENU_ITEM_MEDIA_DISK_BETA_C_FLIP_SET:
    break;

  case UI_MENU_ITEM_MEDIA_DISK_BETA_C_WP_SET:
    break;

  case UI_MENU_ITEM_MEDIA_DISK_BETA_D:
    break;

  case UI_MENU_ITEM_MEDIA_DISK_BETA_D_EJECT:
    break;

  case UI_MENU_ITEM_MEDIA_DISK_BETA_D_FLIP_SET:
    break;

  case UI_MENU_ITEM_MEDIA_DISK_BETA_D_WP_SET:
    break;

  case UI_MENU_ITEM_MEDIA_DISK_OPUS:
    method = @selector(ui_menu_activate_media_disk_opus:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_OPUS_1:
    method = @selector(ui_menu_activate_media_disk_opus_a:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_OPUS_1_EJECT:
    method = @selector(ui_menu_activate_media_disk_opus_a_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_OPUS_1_FLIP_SET:
    method = @selector(ui_menu_activate_media_disk_opus_a_flip:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_OPUS_1_WP_SET:
    method = @selector(ui_menu_activate_media_opus_a_wp_set:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_OPUS_2:
    method = @selector(ui_menu_activate_media_disk_opus_b:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_OPUS_2_EJECT:
    method = @selector(ui_menu_activate_media_disk_opus_b_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_OPUS_2_FLIP_SET:
    method = @selector(ui_menu_activate_media_disk_opus_b_flip:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_OPUS_2_WP_SET:
    method = @selector(ui_menu_activate_media_opus_b_wp_set:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_PLUSD:
    method = @selector(ui_menu_activate_media_disk_plusd:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_PLUSD_1:
    method = @selector(ui_menu_activate_media_disk_plusd_a:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_PLUSD_1_EJECT:
    method = @selector(ui_menu_activate_media_disk_plusd_a_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_PLUSD_1_FLIP_SET:
    method = @selector(ui_menu_activate_media_disk_plusd_a_flip:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_PLUSD_1_WP_SET:
    method = @selector(ui_menu_activate_media_plusd_a_wp_set:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_PLUSD_2:
    method = @selector(ui_menu_activate_media_disk_plusd_b:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_PLUSD_2_EJECT:
    method = @selector(ui_menu_activate_media_disk_plusd_b_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_PLUSD_2_FLIP_SET:
    method = @selector(ui_menu_activate_media_disk_plusd_b_flip:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_PLUSD_2_WP_SET:
    method = @selector(ui_menu_activate_media_plusd_b_wp_set:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_DISCIPLE:
    method = @selector(ui_menu_activate_media_disk_disciple:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_DISCIPLE_1:
    method = @selector(ui_menu_activate_media_disk_disciple_a:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_DISCIPLE_1_EJECT:
    method = @selector(ui_menu_activate_media_disk_disciple_a_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_DISCIPLE_1_FLIP_SET:
    method = @selector(ui_menu_activate_media_disk_disciple_a_flip:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_DISCIPLE_1_WP_SET:
    method = @selector(ui_menu_activate_media_disciple_a_wp_set:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_DISCIPLE_2:
    method = @selector(ui_menu_activate_media_disk_disciple_b:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_DISCIPLE_2_EJECT:
    method = @selector(ui_menu_activate_media_disk_disciple_b_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_DISCIPLE_2_FLIP_SET:
    method = @selector(ui_menu_activate_media_disk_disciple_b_flip:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_DISCIPLE_2_WP_SET:
    method = @selector(ui_menu_activate_media_disciple_b_wp_set:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_DIDAKTIK:
    method = @selector(ui_menu_activate_media_disk_didaktik:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_DIDAKTIK_A:
    method = @selector(ui_menu_activate_media_disk_didaktik_a:);
    break;

  case UI_MENU_ITEM_MEDIA_DISK_DIDAKTIK_A_EJECT:
    method = @selector(ui_menu_activate_media_disk_didaktik_a_eject:);
    break;
      
  case UI_MENU_ITEM_MEDIA_DISK_DIDAKTIK_A_FLIP_SET:
    method = @selector(ui_menu_activate_media_disk_didaktik_a_flip:);
    break;
      
  case UI_MENU_ITEM_MEDIA_DISK_DIDAKTIK_A_WP_SET:
    method = @selector(ui_menu_activate_media_didaktik_a_wp_set:);
    break;
      
  case UI_MENU_ITEM_MEDIA_DISK_DIDAKTIK_B:
    method = @selector(ui_menu_activate_media_disk_didaktik_b:);
    break;
      
  case UI_MENU_ITEM_MEDIA_DISK_DIDAKTIK_B_EJECT:
    method = @selector(ui_menu_activate_media_disk_didaktik_b_eject:);
    break;
      
  case UI_MENU_ITEM_MEDIA_DISK_DIDAKTIK_B_FLIP_SET:
    method = @selector(ui_menu_activate_media_disk_didaktik_b_flip:);
    break;
      
  case UI_MENU_ITEM_MEDIA_DISK_DIDAKTIK_B_WP_SET:
    method = @selector(ui_menu_activate_media_didaktik_b_wp_set:);
    break;
      
  case UI_MENU_ITEM_RECORDING:
    method = @selector(ui_menu_activate_recording:);
    break;
  
  case UI_MENU_ITEM_FILE_MOVIE_RECORDING:
    method = @selector(ui_menu_activate_movie_recording:);
    break;
      
  case UI_MENU_ITEM_FILE_MOVIE_PAUSE:
    method = @selector(ui_menu_activate_movie_pause:);
    break;

  case UI_MENU_ITEM_RECORDING_ROLLBACK:
    method = @selector(ui_menu_activate_recording_rollback:);
    break;

  case UI_MENU_ITEM_AY_LOGGING:
    method = @selector(ui_menu_activate_ay_logging:);
    break;

  case UI_MENU_ITEM_MEDIA_IDE:
    method = @selector(ui_menu_activate_media_ide:);
    break;
    
  case UI_MENU_ITEM_MEDIA_IDE_SIMPLE8BIT:
    method = @selector(ui_menu_activate_media_ide_simple8bit:);
    break;

  case UI_MENU_ITEM_MEDIA_IDE_SIMPLE8BIT_MASTER_EJECT:
    method = @selector(ui_menu_activate_media_ide_simple8bit_master_eject:);
    break;
    
  case UI_MENU_ITEM_MEDIA_IDE_SIMPLE8BIT_SLAVE_EJECT:
    method = @selector(ui_menu_activate_media_ide_simple8bit_slave_eject:);
    break;
    
  case UI_MENU_ITEM_MEDIA_IDE_ZXATASP:
    method = @selector(ui_menu_activate_media_ide_zxatasp:);
    break;

  case UI_MENU_ITEM_MEDIA_IDE_ZXATASP_MASTER_EJECT:
    method = @selector(ui_menu_activate_media_ide_zxatasp_master_eject:);
    break;
    
  case UI_MENU_ITEM_MEDIA_IDE_ZXATASP_SLAVE_EJECT:
    method = @selector(ui_menu_activate_media_ide_zxatasp_slave_eject:);
    break;
    
  case UI_MENU_ITEM_MEDIA_IDE_ZXCF:
    method = @selector(ui_menu_activate_media_ide_zxcf:);
    break;

  case UI_MENU_ITEM_MEDIA_IDE_ZXCF_EJECT:
    method = @selector(ui_menu_activate_media_ide_zxcf_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_IDE_DIVMMC:
    method = @selector(ui_menu_activate_media_ide_divmmc:);
    break;

  case UI_MENU_ITEM_MEDIA_IDE_DIVMMC_EJECT:
    method = @selector(ui_menu_activate_media_ide_divmmc_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_IDE_ZXMMC:
    method = @selector(ui_menu_activate_media_ide_zxmmc:);
    break;

  case UI_MENU_ITEM_MEDIA_IDE_ZXMMC_EJECT:
    method = @selector(ui_menu_activate_media_ide_zxmmc_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_IF1:
    method = @selector(ui_menu_activate_media_if1:);
    break;

  case UI_MENU_ITEM_MEDIA_IF1_M1_EJECT:
    method = @selector(ui_menu_activate_media_if1_m1_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_IF1_M1_WP_SET:
    method = @selector(ui_menu_activate_media_if1_m1_wp_set:);
    break;

  case UI_MENU_ITEM_MEDIA_IF1_M2_EJECT:
    method = @selector(ui_menu_activate_media_if1_m2_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_IF1_M2_WP_SET:
    method = @selector(ui_menu_activate_media_if1_m2_wp_set:);
    break;

  case UI_MENU_ITEM_MEDIA_IF1_M3_EJECT:
    method = @selector(ui_menu_activate_media_if1_m3_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_IF1_M3_WP_SET:
    method = @selector(ui_menu_activate_media_if1_m3_wp_set:);
    break;

  case UI_MENU_ITEM_MEDIA_IF1_M4_EJECT:
    method = @selector(ui_menu_activate_media_if1_m4_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_IF1_M4_WP_SET:
    method = @selector(ui_menu_activate_media_if1_m4_wp_set:);
    break;

  case UI_MENU_ITEM_MEDIA_IF1_M5_EJECT:
    method = @selector(ui_menu_activate_media_if1_m5_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_IF1_M5_WP_SET:
    method = @selector(ui_menu_activate_media_if1_m5_wp_set:);
    break;

  case UI_MENU_ITEM_MEDIA_IF1_M6_EJECT:
    method = @selector(ui_menu_activate_media_if1_m6_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_IF1_M6_WP_SET:
    method = @selector(ui_menu_activate_media_if1_m6_wp_set:);
    break;

  case UI_MENU_ITEM_MEDIA_IF1_M7_EJECT:
    method = @selector(ui_menu_activate_media_if1_m7_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_IF1_M7_WP_SET:
    method = @selector(ui_menu_activate_media_if1_m7_wp_set:);
    break;

  case UI_MENU_ITEM_MEDIA_IF1_M8_EJECT:
    method = @selector(ui_menu_activate_media_if1_m8_eject:);
    break;

  case UI_MENU_ITEM_MEDIA_IF1_M8_WP_SET:
    method = @selector(ui_menu_activate_media_if1_m8_wp_set:);
    break;

  case UI_MENU_ITEM_MEDIA_IF1_RS232_UNPLUG_R:
  case UI_MENU_ITEM_MEDIA_IF1_RS232_UNPLUG_T:
  case UI_MENU_ITEM_MEDIA_IF1_SNET_UNPLUG:
    break;

  case UI_MENU_ITEM_MACHINE_PROFILER:
    method = @selector(ui_menu_activate_machine_profiler:);
    break;

  case UI_MENU_ITEM_MEDIA_IDE_DIVIDE:
    method = @selector(ui_menu_activate_media_ide_divide:);
    break;

  case UI_MENU_ITEM_MEDIA_IDE_DIVIDE_MASTER_EJECT:
    method = @selector(ui_menu_activate_media_ide_divide_master_eject:);
    break;
    
  case UI_MENU_ITEM_MEDIA_IDE_DIVIDE_SLAVE_EJECT:
    method = @selector(ui_menu_activate_media_ide_divide_slave_eject:);
    break;
    
  case UI_MENU_ITEM_TAPE_RECORDING:
    method = @selector(ui_menu_activate_tape_record:);
    break;
    
  case UI_MENU_ITEM_FILE_SVG_CAPTURE:
    break;

  case UI_MENU_ITEM_MACHINE_DIDAKTIK80_SNAP:
    method = @selector(ui_menu_activate_didaktik80_snap:);
    break;

  case UI_MENU_ITEM_MACHINE_MULTIFACE:
    method = @selector(ui_menu_activate_multiface:);
    break;
      
  default:
    ui_error( UI_ERROR_ERROR, "Attempt to activate unknown menu item %d",
              item );
    return 1;

  }

  if( method )
    emulation_session_perform_on_main_thread(
      [FuseController singleton], method, activeBool, NO );

  return 0;
}

int
cocoaui_confirm( const char *message )
{
  int confirm = 0;
  int result;

  if( !settings_current.confirm_actions ) return 1;

  if( ui_mouse_grabbed ) ui_mouse_grabbed = ui_mouse_release( 1 );

  [[EmulationSessionController instance] pause];

  result = NSRunAlertPanel(@"Confirm", @(message), @"OK", @"Cancel", nil);

  if( result == NSAlertDefaultReturn ) confirm = 1;

  [[EmulationSessionController instance] unpause];

  return confirm;
}
