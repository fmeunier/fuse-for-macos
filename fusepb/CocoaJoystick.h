/* CocoaJoystick.h: worker-owned physical controller samples
   Copyright (c) 2026 Fredrick Meunier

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

#ifndef FUSE_COCOA_JOYSTICK_H
#define FUSE_COCOA_JOYSTICK_H

#include "fuse-host.h"

typedef struct cocoa_pad_sample {
  int x, y;
  unsigned buttons;
} cocoa_pad_sample;

/* Samples are complete levels, not edges. A missing device is all zero. */
struct _SDL_Joystick;
cocoa_pad_sample cocoa_joystick_sample( struct _SDL_Joystick *device, int x, int y );
fuse_host_operation_result cocoa_joystick_apply( const cocoa_pad_sample pads[2] );
/* Pair a successful suspend with resume around a keyboard change. Clear
   instead when focus or slot ownership changes. */
fuse_host_operation_result cocoa_joystick_suspend( void );
void cocoa_joystick_resume( void );
void cocoa_joystick_clear( void );

#endif
