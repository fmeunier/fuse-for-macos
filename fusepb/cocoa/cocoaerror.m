/* cocoaerror.m: handle errors for Mac OS X Cocoa UI
   Copyright (c) 2002 Philip Kendall
   Copyright (c) 2002-2004 Fredrick Meunier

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

   E-mail: philip-fuse@shadowmagic.org.uk

*/

#include <config.h>

#import <Foundation/NSString.h>
#import <AppKit/NSPanel.h>

#include <stdarg.h>
#include <stdio.h>
#include <unistd.h>

#import "models/EmulationSessionController.h"
#import "models/Emulator.h"
#import "controllers/FuseController.h"

#include "fuse.h"
#include "ui/ui.h"
#include "ui/ui_internals.h"
#include "settings.h"
static int
aqua_verror( ui_error_level severity, const char *message )
{
  NSString *alertString = @(message);

  switch( severity ) {
  case UI_ERROR_INFO:
    emulation_session_perform_on_main_thread(
      [FuseController singleton], @selector(showAlertPanel:), alertString,
      NO );
    break;
  case UI_ERROR_ERROR:
  default:
    emulation_session_perform_on_main_thread(
      [FuseController singleton], @selector(showCriticalAlertPanel:),
      alertString, NO );
    break;
  }

  return 0;
}

int
ui_error_specific( ui_error_level severity, const char *message )
{
  /* Machine selection reports a terminal failure once, after shutdown. */
  if( severity == UI_ERROR_ERROR && cocoa_capture_machine_error( message ) )
    return 0;
  /* Internal tests deliberately exercise error paths and report to stderr. */
  if( !settings_current.unittests && !settings_current.full_screen ) {
    return aqua_verror( severity, message );
  }
  return 0;
}
