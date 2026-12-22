/* CocoaJoystick.c: sample the Mac SDL backend on the Fuse owner thread.
   Copyright (c) 2006, 2026 Fredrick Meunier

   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.

   This program is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
   GNU General Public License for more details.

   You should have received a copy of the GNU General Public License along
   with this program; if not, write to the Free Software Foundation, Inc.,
   51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
*/

#include <config.h>

#include <string.h>

#include "CocoaJoystick.h"
#include "fuse-engine.h"
#include "fuse-host-input.h"
#include "keyboard.h"
#include "peripherals/joystick.h"
#include <settings.h>
#include <settings_cocoa.h>
#include "cocoa/SDL_joystick/SDL_joystick.h"
#include "ui/ui.h"
#include "ui/uijoystick.h"

#define BUTTON_COUNT 15

static SDL_Joystick *devices[2];

/* The generated fields are not in numeric order. */
#define FIRE_KEYS(n) { \
  settings_current.joystick_##n##_fire_1, settings_current.joystick_##n##_fire_2, \
  settings_current.joystick_##n##_fire_3, settings_current.joystick_##n##_fire_4, \
  settings_current.joystick_##n##_fire_5, settings_current.joystick_##n##_fire_6, \
  settings_current.joystick_##n##_fire_7, settings_current.joystick_##n##_fire_8, \
  settings_current.joystick_##n##_fire_9, settings_current.joystick_##n##_fire_10, \
  settings_current.joystick_##n##_fire_11, settings_current.joystick_##n##_fire_12, \
  settings_current.joystick_##n##_fire_13, settings_current.joystick_##n##_fire_14, \
  settings_current.joystick_##n##_fire_15 }

typedef struct pad_action {
  fuse_host_joystick slot;
  fuse_host_joystick_button button;
  fuse_host_key key; /* Zero for an interface action. */
} pad_action;

typedef struct pad_actions {
  size_t count;
  pad_action items[2 * ( 2 + BUTTON_COUNT )];
} pad_actions;

/* 1.10.2 exposes no host observation for physical input. Compare the raw
   physical matrix and interface latches on the owner, not CPU port reads
   (which would include synthetic typing). No borrowed data leaves here. */
typedef struct physical_input {
  libspectrum_byte keys[KEYBOARD_HALFROWS], kempston, timex1, timex2, fuller;
} physical_input;

static pad_actions requested, owned;
static physical_input observed;

static physical_input
observe( void )
{
  physical_input state;
  libspectrum_byte attached;
  memcpy( state.keys, keyboard_return_values, sizeof( state.keys ) );
  state.kempston = joystick_kempston_read( 0, &attached );
  state.timex1 = joystick_timex_read( 0, 0 );
  state.timex2 = joystick_timex_read( 0, 1 );
  state.fuller = joystick_fuller_read( 0, &attached );
  return state;
}

static fuse_host_operation_result
send_action( pad_action action, int pressed )
{
  if( action.key ) return fuse_host_spectrum_key_event( action.key, pressed );
  return fuse_host_joystick_event( action.slot, action.button, pressed );
}

/* Remove only edges that the pads added. A key already down on the Mac
   keyboard belongs to that keyboard, even for Cursor/Sinclair outputs. */
fuse_host_operation_result
cocoa_joystick_suspend( void )
{
  /* A nested keyboard callback can arrive while the engine is operating.
     Even an entirely shared sample must not be re-read in that callback. */
  if( requested.count ) {
    fuse_host_operation_result result = fuse_engine_check_operation();
    if( result != FUSE_HOST_OPERATION_OK ) return result;
  }
  while( owned.count ) {
    fuse_host_operation_result result = send_action( owned.items[owned.count - 1], 0 );
    if( result != FUSE_HOST_OPERATION_OK ) return result;
    owned.count--;
  }
  return FUSE_HOST_OPERATION_OK;
}

void
cocoa_joystick_clear( void )
{
  if( cocoa_joystick_suspend() == FUSE_HOST_OPERATION_OK ) requested.count = 0;
}

/* Each normalized press changes at most one bit. Alias detection therefore
   works across devices, interface slots and direct matrix bindings without
   duplicating Fuse's translation tables. No engine turn runs mid-update. */
static fuse_host_operation_result
apply_pads( void )
{
  size_t i;
  physical_input before;
  if( !requested.count ) return FUSE_HOST_OPERATION_OK;
  before = observe();
  for( i = 0; i < requested.count; i++ ) {
    pad_action action = requested.items[i];
    fuse_host_operation_result result = send_action( action, 1 );
    if( result != FUSE_HOST_OPERATION_OK ) {
      requested.count = 0;
      return result;
    }
    observed = observe();
    if( memcmp( &before, &observed, sizeof( before ) ) )
      owned.items[owned.count++] = action;
    before = observed;
  }
  return FUSE_HOST_OPERATION_OK;
}

void
cocoa_joystick_resume( void )
{
  if( requested.count && !owned.count ) apply_pads();
}

static fuse_host_key
matrix_key( int key )
{
  if( key >= KEYBOARD_a && key <= KEYBOARD_z ) return FUSE_HOST_KEY_A + ( key - KEYBOARD_a );
  if( key >= KEYBOARD_0 && key <= KEYBOARD_9 ) return FUSE_HOST_KEY_0 + ( key - KEYBOARD_0 );
  switch( key ) {
  case KEYBOARD_space: return FUSE_HOST_KEY_SPACE;
  case KEYBOARD_Enter: return FUSE_HOST_KEY_ENTER;
  case KEYBOARD_Caps: return FUSE_HOST_KEY_CAPS;
  case KEYBOARD_Symbol: return FUSE_HOST_KEY_SYMBOL;
  default: return 0;
  }
}

static void
map_pad( pad_actions *actions, const cocoa_pad_sample *pad, fuse_host_joystick slot,
         const int keys[BUTTON_COUNT] )
{
  int i, fire = 0;
  if( pad->x < -16384 || pad->x > 16384 )
    actions->items[actions->count++] = (pad_action){ slot,
      pad->x < 0 ? FUSE_HOST_JOYSTICK_LEFT : FUSE_HOST_JOYSTICK_RIGHT, 0 };
  if( pad->y < -16384 || pad->y > 16384 )
    actions->items[actions->count++] = (pad_action){ slot,
      pad->y < 0 ? FUSE_HOST_JOYSTICK_UP : FUSE_HOST_JOYSTICK_DOWN, 0 };
  for( i = 0; i < BUTTON_COUNT; i++ ) {
    if( !( pad->buttons & ( 1u << i ) ) ) continue;
    if( keys[i] == KEYBOARD_JOYSTICK_FIRE || keys[i] == KEYBOARD_MENU ) {
      /* Cocoa has no widget menu: Menu is another Fire binding. */
      fire = 1;
    } else {
      fuse_host_key key = matrix_key( keys[i] );
      if( key ) actions->items[actions->count++] = (pad_action){ slot, 0, key };
    }
  }
  if( fire ) actions->items[actions->count++] = (pad_action){ slot, FUSE_HOST_JOYSTICK_FIRE, 0 };
}

fuse_host_operation_result
cocoa_joystick_apply( const cocoa_pad_sample pads[2] )
{
  fuse_host_operation_result result = fuse_engine_check_operation();
  if( result != FUSE_HOST_OPERATION_OK ) return result;
  const int keys[2][BUTTON_COUNT] = { FIRE_KEYS(1), FIRE_KEYS(2) };
  pad_actions next = { 0 };
  map_pad( &next, &pads[0], FUSE_HOST_JOYSTICK_1, keys[0] );
  map_pad( &next, &pads[1], FUSE_HOST_JOYSTICK_2, keys[1] );
  if( next.count == requested.count &&
      !memcmp( next.items, requested.items, next.count * sizeof( pad_action ) ) ) {
    if( !next.count ) return FUSE_HOST_OPERATION_OK;
    physical_input current = observe();
    if( !memcmp( &current, &observed, sizeof( current ) ) ) return FUSE_HOST_OPERATION_OK;
  }
  result = cocoa_joystick_suspend();
  if( result != FUSE_HOST_OPERATION_OK ) return result;
  requested = next;
  return apply_pads();
}

int
ui_joystick_init( void )
{
  int i, count, numbers[2] = { cocoa_adapter.joy1_number, cocoa_adapter.joy2_number };
  if( SDL_JoystickInit() ) {
    ui_error( UI_ERROR_ERROR, "failed to initialise joystick subsystem" );
    return 0;
  }
  count = SDL_NumJoysticks();
  for( i = 0; i < 2; i++ ) {
    if( numbers[i] >= 1 && numbers[i] <= count )
      devices[i] = SDL_JoystickOpen( numbers[i] - 1 );
  }
  return count;
}

cocoa_pad_sample
cocoa_joystick_sample( SDL_Joystick *device, int x, int y )
{
  cocoa_pad_sample pad = { 0 };
  int i, axes, buttons;
  if( !device ) return pad;
  axes = SDL_JoystickNumAxes( device );
  if( x >= 0 && x < axes ) pad.x = SDL_JoystickGetAxis( device, x );
  if( y >= 0 && y < axes ) pad.y = SDL_JoystickGetAxis( device, y );
  buttons = SDL_JoystickNumButtons( device );
  for( i = 0; i < buttons && i < BUTTON_COUNT; i++ )
    if( SDL_JoystickGetButton( device, i ) ) pad.buttons |= 1u << i;
  return pad;
}

void
ui_joystick_poll( void )
{
  cocoa_pad_sample pads[2];
  if( !devices[0] && !devices[1] ) return;
  SDL_JoystickUpdate();
  pads[0] = cocoa_joystick_sample( devices[0], cocoa_adapter.joy1_xaxis, cocoa_adapter.joy1_yaxis );
  pads[1] = cocoa_joystick_sample( devices[1], cocoa_adapter.joy2_xaxis, cocoa_adapter.joy2_yaxis );
  cocoa_joystick_apply( pads );
}

void
ui_joystick_end( void )
{
  int i;
  /* Engine teardown is not a host operation window. */
  owned.count = requested.count = 0;
  for( i = 0; i < 2; i++ ) {
    if( devices[i] ) SDL_JoystickClose( devices[i] );
    devices[i] = NULL;
  }
  SDL_JoystickQuit();
}
