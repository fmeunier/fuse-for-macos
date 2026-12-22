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
#include "automation/automation.h"
#include "fuse-engine.h"
#include "models/HostDiagnostics.h"

/* Fuse 1.10.2 has no diagnostic callback on bulk preparation. Only ui.c
   is built with ENABLE_AUTOMATION, exposing its diagnostic tap without
   running automation. Replace this adapter when the bulk API supports it. */
static _Thread_local void *diagnostic_inbox;

void
automation_diagnostic( ui_error_level severity, const char *message )
{
  if( !diagnostic_inbox || !fuse_host_resources_active() ) return;
  fuse_diagnostic_level level = FUSE_DIAGNOSTIC_ERROR;
  if( severity == UI_ERROR_INFO ) level = FUSE_DIAGNOSTIC_INFO;
  if( severity == UI_ERROR_WARNING ) level = FUSE_DIAGNOSTIC_WARNING;
  cocoa_copy_host_diagnostic( diagnostic_inbox, level, message );
}

fuse_init_result
cocoa_prepare_with_inbox( const settings_info *host,
                          const fuse_host_resources *resources, NSMutableArray *inbox )
{
  /* Borrow the session's inbox through failure cleanup or normal shutdown.
     A rejected second preparation must not detach the live session. */
  void *previous = diagnostic_inbox;
  diagnostic_inbox = (__bridge void *)inbox;
  fuse_init_result result = fuse_host_prepare_settings( host, resources );
  if( result != FUSE_INIT_READY ) diagnostic_inbox = previous;
  return result;
}

void
cocoa_detach_diagnostics( void )
{
  diagnostic_inbox = NULL;
}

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
