/* keystate.c: keyboard input state machine - prevents problems with pressing
               one "special" key and releasing another (because more than one
               were pressed or shift was released before the key)
   Copyright (c) 2010 Fredrick Meunier

   $Id$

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

   Author contact information:

   E-mail: fredm@spamcop.net

*/

#include <config.h>

#include "keystate.h"
#include "fuse-joystick.h"
#include "keyboard.h"
#include <settings.h>

static input_key current_special;
static int normal_count;

/* Some native punctuation has no Spectrum translation in Fuse 1.10.2.
   Prefer the core mapping whenever present, including keyboard joystick
   bindings. The worker scopes disabled joystick input to TYPE_NONE. */
static fuse_host_operation_result
special_event( input_key key, int pressed )
{
  fuse_host_key target;
  fuse_host_operation_result result;

  switch( key ) {
  case INPUT_KEY_at:          target = FUSE_HOST_KEY_2; break;
  case INPUT_KEY_percent:     target = FUSE_HOST_KEY_5; break;
  case INPUT_KEY_asciicircum: target = FUSE_HOST_KEY_H; break;
  case INPUT_KEY_ampersand:   target = FUSE_HOST_KEY_6; break;
  case INPUT_KEY_parenleft:   target = FUSE_HOST_KEY_8; break;
  case INPUT_KEY_underscore:  target = FUSE_HOST_KEY_0; break;
  case INPUT_KEY_quotedbl:    target = FUSE_HOST_KEY_P; break;
  case INPUT_KEY_greater:     target = FUSE_HOST_KEY_T; break;
  case INPUT_KEY_question:    target = FUSE_HOST_KEY_C; break;
  default: return fuse_host_keyboard_event( key, pressed );
  }

  if( keyboard_get_spectrum_keys( key ) ||
      ( settings_current.joystick_keyboard_output != JOYSTICK_TYPE_NONE &&
        ( key == settings_current.joystick_keyboard_up ||
          key == settings_current.joystick_keyboard_down ||
          key == settings_current.joystick_keyboard_left ||
          key == settings_current.joystick_keyboard_right ||
          key == settings_current.joystick_keyboard_fire ) ) )
    return fuse_host_keyboard_event( key, pressed );

  result = fuse_host_spectrum_key_event( target, pressed );
  if( result != FUSE_HOST_OPERATION_OK ) return result;
  return fuse_host_spectrum_key_event( FUSE_HOST_KEY_SYMBOL, pressed );
}

/* Recreated key-down packets encode both edges. For ordinary typing keep
   Cocoa's exclusive composite-key policy. Commit state only after admission;
   normalized input calls are synchronous and do not enter UI dispatch. */
fuse_host_operation_result
process_keyevent( enum events event, input_key keysym )
{
  fuse_host_operation_result result;
  int pressed = event == PRESS_NORMAL || event == PRESS_SPECIAL;

  if( settings_current.recreated_spectrum )
    return fuse_host_keyboard_event( keysym, pressed );

  switch( event ) {
  case PRESS_NORMAL:
    /* As before, the first normal press during a special cancels it. */
    result = current_special ? special_event( current_special, 0 ) :
                               fuse_host_keyboard_event( keysym, 1 );
    if( result == FUSE_HOST_OPERATION_OK ) {
      current_special = INPUT_KEY_NONE;
      normal_count++;
    }
    return result;
  case RELEASE_NORMAL:
    if( !normal_count ) break;
    result = fuse_host_keyboard_event( keysym, 0 );
    if( result == FUSE_HOST_OPERATION_OK ) normal_count--;
    return result;
  case PRESS_SPECIAL:
    if( normal_count ) break;
    if( current_special ) {
      result = special_event( current_special, 0 );
    } else {
      result = fuse_host_spectrum_key_event( FUSE_HOST_KEY_CAPS, 0 );
      if( result == FUSE_HOST_OPERATION_OK )
        result = fuse_host_spectrum_key_event( FUSE_HOST_KEY_SYMBOL, 0 );
    }
    if( result != FUSE_HOST_OPERATION_OK ) return result;
    result = special_event( keysym, 1 );
    if( result == FUSE_HOST_OPERATION_OK ) current_special = keysym;
    return result;
  case RELEASE_SPECIAL:
    if( current_special != keysym ) break;
    result = special_event( keysym, 0 );
    if( result == FUSE_HOST_OPERATION_OK ) current_special = INPUT_KEY_NONE;
    return result;
  default:
    return FUSE_HOST_OPERATION_INVALID_ARGUMENT;
  }
  return FUSE_HOST_OPERATION_OK;
}

void
reset_keystate( void )
{
  current_special = INPUT_KEY_NONE;
  normal_count = 0;
}
