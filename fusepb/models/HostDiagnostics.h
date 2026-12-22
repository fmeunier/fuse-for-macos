/* Worker-owned diagnostic inbox. Keep the mutable array alive through
   shutdown (or failed preparation). Drain only after returning from Fuse. */
#ifndef COCOA_HOST_DIAGNOSTICS_H
#define COCOA_HOST_DIAGNOSTICS_H

#import <Foundation/Foundation.h>
#include "fuse-host.h"
#include "fuse-host-settings.h"

fuse_init_result cocoa_prepare_with_inbox( const settings_info *host,
  const fuse_host_resources *resources, NSMutableArray *inbox );
void cocoa_detach_diagnostics( void );

static inline void
cocoa_copy_host_diagnostic( void *context, fuse_diagnostic_level level,
                            const char *message )
{
  NSMutableArray *inbox = (__bridge NSMutableArray *)context;
  NSString *text = [NSString stringWithUTF8String:message];
  if( !text ) text = [NSString stringWithCString:message encoding:NSISOLatin1StringEncoding];
  /* The RZX layer supplies actionable replay guidance separately. */
  if( [text hasPrefix:@"libspectrum: libspectrum_rzx_playback_frame: wrong number of INs in frame "] )
    return;
  [inbox addObject:@{ @"level": @(level), @"message": text }];
}

static inline void
cocoa_deliver_host_diagnostics( NSMutableArray *inbox, void (^receive)(NSArray *) )
{
  if( !inbox.count ) return;
  NSArray *batch = [NSArray arrayWithArray:inbox];
  [inbox removeAllObjects];
  dispatch_async( dispatch_get_main_queue(), ^{ receive( batch ); } );
}

#endif
