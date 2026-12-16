/* One-shot core commands only. Never start an interactive session here. */
#ifndef COCOA_CORE_COMMANDS_H
#define COCOA_CORE_COMMANDS_H

#include <stdlib.h>
#include <string.h>

#include "fuse-engine.h"
#include "fuse-legacy.h"
#include "settings.h"
#include "settings_cocoa.h"

/* Use deterministic core defaults, not the user's machine or media choices. */
static int
cocoa_load_core_command( int *first, int argc, char **argv )
{
  int explicit_machine;
  settings_init_defaults();
  *first = cocoa_parse_launch_options( &settings_current, argc, argv, &explicit_machine );
  settings_current.autosave_settings = 0;
  return !( settings_current.unittests || settings_current.show_help ||
            settings_current.show_version );
}

/* 1.10.2 bulk preparation clears all three requests. The unit suite also
   tests filesystem ROM fallback, which host resource callbacks bypass.
   Keep the released engine's command runner separate from host startup. */
static void
cocoa_run_core_command_if_requested( int argc, char **argv )
{
  for( int i = 1; i < argc && strcmp( argv[i], "--" ); i++ ) {
    const char *arg = argv[i];
    if( strcmp( arg, "--unittests" ) && strcmp( arg, "--version" ) &&
        strcmp( arg, "-V" ) && strcmp( arg, "--help" ) && strcmp( arg, "-h" ) )
      continue;

    int status = 1;
    switch( fuse_engine_prepare_legacy( argc, argv, cocoa_load_core_command, NULL, 0 ) ) {
    case FUSE_INIT_HELP:
    case FUSE_INIT_VERSION:
      exit( 0 );
    case FUSE_INIT_READY:
      if( settings_current.unittests && fuse_legacy_execute( &status ) ) status = 1;
      fuse_shutdown();
      exit( status );
    default:
      exit( 1 );
    }
  }
}

#endif
