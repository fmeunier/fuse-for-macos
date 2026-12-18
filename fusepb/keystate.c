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
#include "settings.h"

static input_key current_special;
static int normal_count;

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
    result = current_special ? fuse_host_keyboard_event( current_special, 0 ) :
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
      result = fuse_host_keyboard_event( current_special, 0 );
    } else {
      result = fuse_host_spectrum_key_event( FUSE_HOST_KEY_CAPS, 0 );
      if( result == FUSE_HOST_OPERATION_OK )
        result = fuse_host_spectrum_key_event( FUSE_HOST_KEY_SYMBOL, 0 );
    }
    if( result != FUSE_HOST_OPERATION_OK ) return result;
    result = fuse_host_keyboard_event( keysym, 1 );
    if( result == FUSE_HOST_OPERATION_OK ) current_special = keysym;
    return result;
  case RELEASE_SPECIAL:
    if( current_special != keysym ) break;
    result = fuse_host_keyboard_event( keysym, 0 );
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
