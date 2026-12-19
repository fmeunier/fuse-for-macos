/* PreferencesController.m: Routines for dealing with the Preferences Panel
   Copyright (c) 2005 Fredrick Meunier

   $Id$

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

#include <libspectrum.h>

#include <string.h>

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "FuseController.h"
#import "EmulationSessionController.h"
#import "JoystickConfigurationController.h"
#import "PreferencesBridges.h"
#import "PreferencesController.h"
#import "SettingsDraft.h"
#import "CAMachines.h"
#import "Joysticks.h"
#import "HIDJoysticks.h"

#import "ScalerNameToIdTransformer.h"
#import "MachineScalerIsEnabled.h"
#import "MachineNameToIdTransformer.h"
#import "VolumeSliderToPrefTransformer.h"

#include "fuse.h"
#include "keyboard.h"
#include "joystick.h"
#include "options_cocoa.h"
#include "settings.h"
#include "settings_cocoa.h"
#include "sound.h"
#include "machine.h"
#include "utils.h"
#include "ui.h"

#define NONE 100
#define PREFERENCES_CONTENT_WIDTH 680

@interface PreferencesRootContainerView : NSView

- (void)configureWithController:(NSObject *)controller
          machineRomsController:(NSArrayController *)machineRomsController
                     draftStore:(NSUserDefaults *)store;
- (void)endEditingSession;
- (void)refreshROMSelection;
- (void)selectPaneWithIdentifier:(NSString *)identifier;
- (NSSize)preferredPaneSize;
- (void)schedulePeripheralsWarmup;

@end

static NSString *preferences_toolbar_identifiers[] = {
  @"General",
  @"Sound",
  @"Peripherals",
  @"Recording",
  @"Inputs",
  @"ROM",
  @"Machine",
  @"Video",
};

typedef struct KeyComboEntry {
  const char *key;
  keyboard_key_name value;
} KeyComboEntry;

static const KeyComboEntry joystick_configuration_key_menu[] = {
  { "Joystick Fire", KEYBOARD_JOYSTICK_FIRE },

  { "0", KEYBOARD_0 },
  { "1", KEYBOARD_1 },
  { "2", KEYBOARD_2 },
  { "3", KEYBOARD_3 },
  { "4", KEYBOARD_4 },
  { "5", KEYBOARD_5 },
  { "6", KEYBOARD_6 },
  { "7", KEYBOARD_7 },
  { "8", KEYBOARD_8 },
  { "9", KEYBOARD_9 },

  { "A", KEYBOARD_a },
  { "B", KEYBOARD_b },
  { "C", KEYBOARD_c },
  { "D", KEYBOARD_d },
  { "E", KEYBOARD_e },
  { "F", KEYBOARD_f },
  { "G", KEYBOARD_g },
  { "H", KEYBOARD_h },
  { "I", KEYBOARD_i },
  { "J", KEYBOARD_j },
  { "K", KEYBOARD_k },
  { "L", KEYBOARD_l },
  { "M", KEYBOARD_m },

  { "N", KEYBOARD_n },
  { "O", KEYBOARD_o },
  { "P", KEYBOARD_p },
  { "Q", KEYBOARD_q },
  { "R", KEYBOARD_r },
  { "S", KEYBOARD_s },
  { "T", KEYBOARD_t },
  { "U", KEYBOARD_u },
  { "V", KEYBOARD_v },
  { "W", KEYBOARD_w },
  { "X", KEYBOARD_x },
  { "Y", KEYBOARD_y },
  { "Z", KEYBOARD_z },

  { "Space", KEYBOARD_space },
  { "Enter", KEYBOARD_Enter },
  { "Caps Shift", KEYBOARD_Caps },
  { "Symbol Shift", KEYBOARD_Symbol },

  { "Nothing", 1 },
};

static const NSUInteger joystick_configuration_key_menu_count =
  sizeof( joystick_configuration_key_menu ) / sizeof( joystick_configuration_key_menu[0] );

static NSString *preferences_toolbar_symbols[] = {
  @"gearshape",
  @"speaker.wave.2",
  @"externaldrive",
  @"record.circle",
  @"gamecontroller",
  @"memorychip",
  @"desktopcomputer",
  @"sparkles.tv",
};

static NSImage *
preferences_toolbar_image( NSString *symbol_name )
{
  NSImage *image;
  NSImageSymbolConfiguration *configuration;

  configuration = [NSImageSymbolConfiguration configurationWithPointSize:20.0
                                                                  weight:NSFontWeightRegular];
  image = [NSImage imageWithSystemSymbolName:symbol_name
                       accessibilityDescription:nil];
  image = [[image imageWithSymbolConfiguration:configuration] copy];
  [image setTemplate:YES];

  return [image autorelease];
}

static void
replace_preferences_view_subviews( NSView *container, NSView *replacement )
{
  NSEnumerator *enumerator;
  NSView *subview;

  enumerator = [[container subviews] objectEnumerator];
  while( ( subview = [enumerator nextObject] ) ) {
    [subview removeFromSuperview];
  }

  [replacement setFrame:[container bounds]];
  [replacement setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
  [container addSubview:replacement];
}

NSArray *
cocoa_inputs_joysticks( void )
{
  return [[Joystick allJoysticks] valueForKey:@"joystickName"];
}

NSArray *
cocoa_inputs_hid_joysticks( void )
{
  return [[HIDJoystick allJoysticks] valueForKey:@"joystickName"];
}

NSArray *
cocoa_joystick_configuration_key_titles( void )
{
  NSMutableArray *titles;
  NSUInteger i;

  titles = [NSMutableArray arrayWithCapacity:joystick_configuration_key_menu_count];

  for( i = 0; i < joystick_configuration_key_menu_count; i++ ) {
    [titles addObject:@(joystick_configuration_key_menu[i].key)];
  }

  return titles;
}

NSArray *
cocoa_joystick_configuration_key_values( void )
{
  NSMutableArray *values;
  NSUInteger i;

  values = [NSMutableArray arrayWithCapacity:joystick_configuration_key_menu_count];

  for( i = 0; i < joystick_configuration_key_menu_count; i++ ) {
    [values addObject:@(joystick_configuration_key_menu[i].value)];
  }

  return values;
}

NSArray *
cocoa_machine_names( void )
{
  return [[Machine allMachines] valueForKey:@"machineName"];
}

NSArray *
cocoa_machine_ids( void )
{
  NSArray *machines;
  NSMutableArray *machine_ids;
  NSEnumerator *enumerator;
  Machine *machine;

  machines = [Machine allMachines];
  machine_ids = [NSMutableArray arrayWithCapacity:[machines count]];
  enumerator = [machines objectEnumerator];

  while( ( machine = [enumerator nextObject] ) ) {
    const char *machine_id;

    machine_id = machine_get_id( [machine machineType] );
    [machine_ids addObject:machine_id ? @(machine_id) : @""];
  }

  return machine_ids;
}

NSString *cocoa_rom_row_machine_id( NSDictionary *row );

NSString *
cocoa_rom_row_machine_id( NSDictionary *row )
{
  Machine *machine = [row objectForKey:@"machine"];
  const char *identifier = machine ? machine_get_id( [machine machineType] ) : NULL;
  return identifier ? @(identifier) : nil;
}

BOOL cocoa_machine_rom_file_exists( const char *filename );

BOOL
cocoa_machine_rom_file_exists( const char *filename )
{
  char path[ PATH_MAX ];
  NSString *resolved_path;
  NSFileManager *file_manager;
  BOOL is_directory;

  if( filename == NULL || !*filename ) return NO;
  if( utils_find_file_path( filename, path, UTILS_AUXILIARY_ROM ) )
    return NO;

  file_manager = [NSFileManager defaultManager];
  resolved_path = [file_manager stringWithFileSystemRepresentation:path
                                                          length:strlen( path )];
  return [file_manager fileExistsAtPath:resolved_path isDirectory:&is_directory] &&
         !is_directory && [file_manager isReadableFileAtPath:resolved_path];
}

BOOL
cocoa_video_machine_is_timex_enabled( const char *machine )
{
  fuse_machine_info *machine_info = machine_get_machine_info( machine );
  return machine_info && machine_info->timex ? YES : NO;
}

@implementation PreferencesController

+(void) initialize
{
  ScalerNameToIdTransformer *sNToITransformer;
  MachineScalerIsEnabled *machineScalerIsEnabled;
  MachineNameToIdTransformer *mToITransformer;
  VolumeSliderToPrefTransformer *vsToPTransformer;

  sNToITransformer = [[[ScalerNameToIdTransformer alloc] init] autorelease];

  [NSValueTransformer setValueTransformer:sNToITransformer
                                  forName:@"ScalerNameToIdTransformer"];

  machineScalerIsEnabled = [MachineScalerIsEnabled
                                machineScalerIsEnabledWithInt:1];

  [NSValueTransformer setValueTransformer:machineScalerIsEnabled
                                  forName:@"MachineTimexIsEnabled"];

  machineScalerIsEnabled = [MachineScalerIsEnabled
                                machineScalerIsEnabledWithInt:0];

  [NSValueTransformer setValueTransformer:machineScalerIsEnabled
                                  forName:@"MachineTimexIsDisabled"];

  mToITransformer = [[[MachineNameToIdTransformer alloc] init] autorelease];

  [NSValueTransformer setValueTransformer:mToITransformer
                                  forName:@"MachineNameToIdTransformer"];
								  
  vsToPTransformer = [[[VolumeSliderToPrefTransformer alloc] init] autorelease];

  [NSValueTransformer setValueTransformer:vsToPTransformer
                                  forName:@"VolumeSliderToPrefTransformer"];
}

- (void)windowDidLoad 
{ 
  [super windowDidLoad];
  [[self window] setFrameUsingName:@"PreferencesWindow"];
} 

- (void)windowDidMove: (NSNotification *)aNotification 
{ 
  [[self window] saveFrameUsingName:@"PreferencesWindow"];
} 

- (id)init
{
  self = [super initWithWindowNibName:@"Preferences"];

  return self;
}

- (void)awakeFromNib
{
  Class preferences_root_view_class;
  NSUInteger selected_tab;
  NSToolbarItem *item;

  toolbar = [[NSToolbar alloc] initWithIdentifier:@"PreferencesToolbar"];
  [toolbar setAllowsUserCustomization:NO];
  [toolbar setShowsBaselineSeparator:NO];
  [toolbar setDisplayMode:NSToolbarDisplayModeIconAndLabel];
  [toolbar setSizeMode:NSToolbarSizeModeRegular];
  [toolbar setDelegate:self];
  [[self window] setToolbar:toolbar];
  [toolbar release];
  toolbar = [[self window] toolbar];

  preferences_root_view_class = NSClassFromString( @"PreferencesRootContainerView" );
  if( preferences_root_view_class ) {
    preferencesRootContainerView = [[[preferences_root_view_class alloc]
                                     initWithFrame:[[[self window] contentView] bounds]] autorelease];
    [self configurePreferencesRootContainerView];
    replace_preferences_view_subviews( [[self window] contentView], preferencesRootContainerView );
  }

  [[self window] setToolbarStyle:NSWindowToolbarStylePreference];

  selected_tab = [draft.store integerForKey:@"preferencestab"];
  if( selected_tab >= toolbar.items.count ) selected_tab = 0;
  item = [[toolbar items] objectAtIndex:selected_tab];
  [toolbar setSelectedItemIdentifier:[item itemIdentifier]];
  [self selectPrefPanel:item];
}

- (NSArray *)toolbarItemIdentifiers
{
  return @[
    @"General",
    @"Sound",
    @"Peripherals",
    @"Recording",
    @"Inputs",
    @"ROM",
    @"Machine",
    @"Video",
  ];
}

- (NSToolbarItem *)toolbar:(NSToolbar *)bar
        itemForItemIdentifier:(NSString *)item_identifier
    willBeInsertedIntoToolbar:(BOOL)flag
{
  unsigned int i;
  NSToolbarItem *item;

  for( i = 0; i < [self toolbarItemIdentifiers].count; i++ ) {
    if( [item_identifier isEqualToString:preferences_toolbar_identifiers[i]] ) {
      item = [[[NSToolbarItem alloc] initWithItemIdentifier:item_identifier]
              autorelease];
      [item setLabel:preferences_toolbar_identifiers[i]];
      [item setPaletteLabel:preferences_toolbar_identifiers[i]];
      [item setImage:preferences_toolbar_image( preferences_toolbar_symbols[i] )];
      [item setTag:i];
      [item setTarget:self];
      [item setAction:@selector(selectPrefPanel:)];
      [item setAutovalidates:NO];
      return item;
    }
  }

  return nil;
}

- (NSArray *)toolbarAllowedItemIdentifiers:(NSToolbar *)bar
{
  return [self toolbarItemIdentifiers];
}

- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)bar
{
  return [self toolbarItemIdentifiers];
}

/* The ROM bindings need Machine objects, so construct them on AppKit from
   a detached record, never the worker's live settings. */
- (NSMutableArray *)draftROMRows
{
  settings_info local = { 0 };
  cocoa_read_preferences( &local, draft.store );
  NSMutableArray *rows = settings_set_rom_array( &local );
  settings_free( &local );
  return rows;
}

- (void)showWindow:(id)sender
{
  machineSelectionFailed = NO;
  [[EmulationSessionController instance] pause];

  @try {
    NSDictionary *snapshot = [[EmulationSessionController instance] settingsSnapshot];
    if( !snapshot ) return;
    draft = [[SettingsDraft alloc] initWithValues:snapshot];
    if( !draft ) return;

    if( machineRoms ) {
      [machineRoms release];
      machineRoms = nil;
    }

    machineRoms = [self draftROMRows];
    [machineRoms retain];

    [self configurePreferencesRootContainerView];

    [super showWindow:sender];

    [preferencesRootContainerView schedulePeripheralsWarmup];

    [self fixPhantomTypistMode];

    [[NSNotificationCenter defaultCenter] addObserver:self
                           selector:@selector(handleWillClose:)
                               name:NSWindowWillCloseNotification
                             object:[self window]];

    if( [NSApp runModalForWindow:[self window]] == NSModalResponseOK )
      [self applyDraft];
  } @finally {
    /* Balance our pause even if setup fails before the window opens. */
    [[NSNotificationCenter defaultCenter] removeObserver:self
                                  name:NSWindowWillCloseNotification
                                object:nil];
    [preferencesRootContainerView endEditingSession];
    [draft discard];
    [draft release];
    draft = nil;
    /* Leave the modal loop before shutdown can present its final alert. */
    if( machineSelectionFailed ) [[EmulationSessionController instance] stop];
    else [[EmulationSessionController instance] unpause];
  }
}

- (void)fixPhantomTypistMode
{
  NSUserDefaults *currentValues = draft.store;
  const char *setting = [[currentValues stringForKey:@"phantomtypistmode"] UTF8String];
  if( !setting ) setting = "Auto";
  
  if( strcasecmp( setting, "Keyword" ) == 0 ) {
    [currentValues setObject:@"Keyword" forKey:@"phantomtypistmode"];
  } else if( strcasecmp( setting, "Keystroke" ) == 0) {
    [currentValues setObject:@"Keystroke" forKey:@"phantomtypistmode"];
  } else if( strcasecmp( setting, "Menu" ) == 0) {
    [currentValues setObject:@"Menu" forKey:@"phantomtypistmode"];
  } else if( strcasecmp( setting, "Plus 2A" ) == 0 ||
            strcasecmp( setting, "plus2a" ) == 0) {
    [currentValues setObject:@"Plus 2A" forKey:@"phantomtypistmode"];
  } else if( strcasecmp( setting, "Plus 3" ) == 0 ||
            strcasecmp( setting, "plus3" ) == 0) {
    [currentValues setObject:@"Plus 3" forKey:@"phantomtypistmode"];
  } else if( strcasecmp( setting, "Disabled" ) == 0) {
    [currentValues setObject:@"Disabled" forKey:@"phantomtypistmode"];
  } else {
    [currentValues setObject:@"Auto" forKey:@"phantomtypistmode"];
  }
}

- (void)handleWillClose:(NSNotification *)note
{
  [NSApp stopModalWithCode:NSModalResponseOK];
}

- (NSDictionary *)draftEdits
{
  settings_info local = { 0 };
  cocoa_read_preferences( &local, draft.store );
  NSDictionary *beforeROMs = cocoa_preference_values( &local );
  settings_get_rom_array( &local, machineRoms );
  NSDictionary *normalized = cocoa_preference_values( &local );
  settings_free( &local );

  NSDictionary *changes = draft.changes;
  NSMutableDictionary *edits = [NSMutableDictionary dictionary];
  for( NSString *key in normalized ) {
    if( changes[key] || ![normalized[key] isEqual:beforeROMs[key]] )
      edits[key] = normalized[key];
  }
  return edits;
}

- (void)applyDraft
{
  NSDictionary *edits = [self draftEdits];
  if( !edits.count ) return;
  EmulationSessionController *session = [EmulationSessionController instance];
  NSDictionary *reply = [session submitSettings:edits];
  if( [reply[@"result"] intValue] == FUSE_HOST_OPERATION_NEEDS_RESET ) {
    unsigned long generation = [reply[@"generation"] unsignedLongValue];
    BOOL approve = NO;
    @try {
      NSAlert *alert = [[[NSAlert alloc] init] autorelease];
      alert.messageText = @"Reset the Spectrum?";
      alert.informativeText = @"This will discard the running machine’s state and stop any RZX recording or playback. Cancel discards all changes made in Settings.";
      [alert addButtonWithTitle:@"Cancel"];
      [alert addButtonWithTitle:@"Reset"];
      approve = [alert runModal] == NSAlertSecondButtonReturn;
    } @finally {
      reply = [session answerSettings:generation approve:approve];
    }
  }

  fuse_host_operation_result result = reply ? [reply[@"result"] intValue] : FUSE_HOST_OPERATION_BUSY;
  if( result == FUSE_HOST_OPERATION_FAILED ) {
    machineSelectionFailed = YES;
    return;
  }
  NSString *message = reply[@"message"];
  if( result == FUSE_HOST_OPERATION_CANCELLED && !message ) return;
  NSDictionary *values = reply[@"values"];
  if( values ) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    for( NSString *key in edits ) {
      if( values[key] ) [defaults setObject:values[key] forKey:key];
    }
  }
  if( !message && result == FUSE_HOST_OPERATION_OK && values ) return;
  NSAlert *alert = [[[NSAlert alloc] init] autorelease];
  if( result == FUSE_HOST_OPERATION_MEDIA_ERROR )
    alert.messageText = @"Settings applied, but printer output could not be opened.";
  else if( result == FUSE_HOST_OPERATION_OK )
    alert.messageText = values ? @"Settings applied with a warning." : @"Settings applied but could not be read back.";
  else
    alert.messageText = @"Could not apply settings.";
  if( message.length ) alert.informativeText = message;
  [alert runModal];
}

- (IBAction)chooseFile:(id)sender
{
  NSUserDefaults *store = draft.store;
  NSInteger tag = [sender tag];
  if( !store || self.window.attachedSheet || ( tag != 0 && tag != 1 ) ) return;
  NSString *key = tag == 0 ? @"graphicsfile" : @"textfile";
  NSSavePanel *panel = [NSSavePanel savePanel];
  panel.allowedContentTypes = @[ tag == 0 ? UTTypeImage : UTTypePlainText ];
  [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
    if( response == NSModalResponseOK && draft.store == store && panel.URL.path )
      [store setObject:panel.URL.path forKey:key];
  }];
}

- (IBAction)setup:(id)sender
{
  if( !joystickConfigurationController ) {
    joystickConfigurationController = [[JoystickConfigurationController alloc]
                                        init];
  }

  /* Let SwiftUI finish the Setup button action before entering another
     modal loop. Settings is already running in the modal panel mode. */
  [[NSRunLoop mainRunLoop] performInModes:@[ NSModalPanelRunLoopMode ] block:^{
    if( [NSApp modalWindow] == [self window] )
      [joystickConfigurationController showWindow:sender draftStore:draft.store];
  }];
}

- (IBAction)chooseROMFile:(id)sender
{
  NSInteger tag = [sender tag];
  NSMutableDictionary *row = machineRomsController.selectedObjects.firstObject;
  NSUserDefaults *store = draft.store;
  if( !store || !row || self.window.attachedSheet || tag < 0 || tag > 3 ) return;

  /* Settings is already application-modal. Attach the chooser to it and
     apply only to the row and draft that initiated this request. */
  NSString *key = [NSString stringWithFormat:@"rom%ld", (long)tag];
  NSOpenPanel *panel = [NSOpenPanel openPanel];
  panel.allowedContentTypes = @[ [UTType typeWithFilenameExtension:@"rom"] ];
  [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response) {
    if( response != NSModalResponseOK || draft.store != store || !panel.URL.path ) return;
    row[key] = panel.URL.path;
    [preferencesRootContainerView refreshROMSelection];
  }];
}

- (IBAction)resetROMFile:(id)sender
{
  NSString *romString;
  NSString *source_key = nil;
  NSString *dest_key = nil;

  switch( [sender tag] ) {
  case 0:
    source_key = @"default_rom0";
    dest_key = @"rom0";
    break;
  case 1:
    source_key = @"default_rom1";
    dest_key = @"rom1";
    break;
  case 2:
    source_key = @"default_rom2";
    dest_key = @"rom2";
    break;
  case 3:
    source_key = @"default_rom3";
    dest_key = @"rom3";
    break;
  }

  romString = [[machineRomsController selection] valueForKey:source_key];

  /* Update underlying model */
  [[machineRomsController selection] setValue:romString forKey:dest_key];
}

- (IBAction)resetUserDefaults:(id)sender
{
  NSAlert *alert;
  NSModalResponse response;
  NSMutableArray *newMachineRoms;
  unsigned int i;

  alert = [[[NSAlert alloc] init] autorelease];
  [alert setMessageText:@"Are you sure you want to reset all your preferences to the default settings?"];
  [alert setInformativeText:@"Fuse will change all custom settings to the values set when the program was first installed."];
  [alert addButtonWithTitle:@"Cancel"];
  [alert addButtonWithTitle:@"OK"];
  response = [alert runModal];

  if( response != NSAlertSecondButtonReturn ) return;

  [draft resetToValues:cocoa_preference_values( &settings_default )];
  newMachineRoms = settings_set_rom_array( &settings_default );
  for( i=0; i<[newMachineRoms count]; i++ ) {
	[self replaceObjectInMachineRomsAtIndex:i withObject:[newMachineRoms objectAtIndex:i]];
  }
}

- (IBAction)selectPrefPanel:(id)item
{
  NSString *sender;
  NSInteger selected_tag;

  if( item == nil ){  //set the pane to the default.
    sender = @"General";
    [toolbar setSelectedItemIdentifier:sender];
    selected_tag = 0;
  } else {
    sender = [item label];
    selected_tag = [item tag];
  }

  NSWindow *window = [self window];
  // set the title to the name of the Preference Item.
  [window setTitle:sender];

  [preferencesRootContainerView selectPaneWithIdentifier:sender];
  [self applyPreferredPaneSize];

  [draft.store setObject:@(selected_tag) forKey:@"preferencestab"];
}

- (void)applyPreferredPaneSize
{
  NSWindow *window;
  NSRect current_frame;
  NSRect new_frame;
  NSSize content_size;

  if( !preferencesRootContainerView ) return;

  window = [self window];
  content_size = [preferencesRootContainerView preferredPaneSize];
  content_size.width = PREFERENCES_CONTENT_WIDTH;

  current_frame = [window frame];
  new_frame = [window frameRectForContentRect:NSMakeRect( 0, 0,
                                                          content_size.width,
                                                          content_size.height )];
  new_frame.origin.x = current_frame.origin.x;
  new_frame.origin.y = NSMaxY( current_frame ) - new_frame.size.height;

  [window setShowsResizeIndicator:YES];
  [window setFrame:new_frame display:YES animate:YES];
}

// NSToolbar delegate method
- (NSArray *)toolbarSelectableItemIdentifiers:(NSToolbar *)bar
{
  // Every toolbar icon is selectable
  return [[bar items] valueForKey:@"itemIdentifier"];
}

- (void)configurePreferencesRootContainerView
{
  if( !preferencesRootContainerView ) return;

  [preferencesRootContainerView configureWithController:self
                                  machineRomsController:machineRomsController
                                             draftStore:draft.store];
}

- (unsigned int)countOfMachineRoms
{
  return [machineRoms count];
}

- (id)objectInMachineRomsAtIndex:(unsigned int)index
{
  return [machineRoms objectAtIndex:index];
}

- (void)insertObject:(id)anObject inMachineRomsAtIndex:(unsigned int)index
{
  [machineRoms insertObject:anObject atIndex:index];
}

- (void)removeObjectFromMachineRomsAtIndex:(unsigned int)index
{
  [machineRoms removeObjectAtIndex:index];
}

- (void)replaceObjectInMachineRomsAtIndex:(unsigned int)index withObject:(id)anObject
{
  [machineRoms replaceObjectAtIndex:index withObject:anObject];
}

@end
