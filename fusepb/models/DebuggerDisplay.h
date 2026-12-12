/* Convert the worker's owned stop to immutable Foundation values before
   returning to the scheduler. Only the delivery block runs on AppKit's queue. */
#ifndef COCOA_DEBUGGER_DISPLAY_H
#define COCOA_DEBUGGER_DISPLAY_H

#import <Foundation/Foundation.h>
#include <string.h>
#include "WorkerDebugger.h"
#include "machine.h"
#include "peripherals/scld.h"
#include "settings.h"
#include "spectrum.h"
#include "peripherals/ula.h"
#include "peripherals/ide/zxcf.h"

static inline NSString *
debugger_display_word( libspectrum_word value, BOOL decimal )
{
  return decimal ? [NSString stringWithFormat:@"%5d", value] :
                   [NSString stringWithFormat:@"0x%04X", value];
}

static inline NSDictionary *
debugger_display_breakpoint( const fuse_debugger_breakpoint_info *bp, BOOL decimal )
{
  NSString *value = @"";
  switch( bp->type ) {
  case DEBUGGER_BREAKPOINT_TYPE_EXECUTE:
  case DEBUGGER_BREAKPOINT_TYPE_READ:
  case DEBUGGER_BREAKPOINT_TYPE_WRITE:
    value = debugger_display_word( bp->value.address.offset, decimal );
    if( bp->value.address.source )
      value = [NSString stringWithFormat:@"%s:%@:%@", bp->value.address.source,
               debugger_display_word( bp->value.address.page, decimal ), value];
    break;
  case DEBUGGER_BREAKPOINT_TYPE_PORT_READ:
  case DEBUGGER_BREAKPOINT_TYPE_PORT_WRITE:
    value = [NSString stringWithFormat:@"%@:%@",
             debugger_display_word( bp->value.port.mask, decimal ),
             debugger_display_word( bp->value.port.port, decimal )];
    break;
  case DEBUGGER_BREAKPOINT_TYPE_TIME:
    value = [NSString stringWithFormat:@"%5u", (unsigned)bp->value.tstates];
    break;
  case DEBUGGER_BREAKPOINT_TYPE_EVENT:
    value = [NSString stringWithFormat:@"%s:%s", bp->value.event.type,
             bp->value.event.detail];
    break;
  }
  return @{ @"id": @(bp->id).stringValue, @"type": @(debugger_breakpoint_type_text[bp->type]),
            @"value": value, @"ignore": @(bp->ignore).stringValue,
            @"life": @(debugger_breakpoint_life_text[bp->life]),
            @"condition": bp->condition ? @(bp->condition) : @"" };
}

static inline void
debugger_display_send( const worker_debugger_stop *stop, BOOL decimal,
                       void (^receive)(NSDictionary *) )
{
  const fuse_debugger_views *views = stop->views;
  NSMutableArray *instructions = [NSMutableArray array];
  NSMutableArray *stack = [NSMutableArray array];
  NSMutableArray *breakpoints = [NSMutableArray array];
  NSMutableArray *events = [NSMutableArray array];
  NSMutableArray *pages = [NSMutableArray array];
  size_t i;

  for( i = 0; i < WORKER_DEBUGGER_ROWS; i++ ) {
    const worker_debugger_instruction *row = &stop->instructions[i];
    size_t index = WORKER_DEBUGGER_ROWS - 1 - i;
    libspectrum_word address = stop->registers.sp.w + 2 * index;
    [instructions addObject:@{ @"address": debugger_display_word( row->address, decimal ),
                               @"instruction": @(row->text) }];
    [stack addObject:@{ @"address": debugger_display_word( address, decimal ),
                        @"value": debugger_display_word( stop->stack[index], decimal ),
                        @"destination": @(stop->stack[index]) }];
  }
  for( i = 0; i < views->breakpoint_count; i++ )
    [breakpoints addObject:debugger_display_breakpoint( &views->breakpoints[i], decimal )];
  for( i = 0; i < views->event_count; i++ )
    [events addObject:@{ @"time": @(views->events[i].tstates), @"type": @(views->events[i].name) }];
  for( i = 0; i < views->page_count; i++ ) {
    const fuse_debugger_page_info *page = &views->pages[i];
    if( i ) {
      const fuse_debugger_page_info *prev = page - 1;
      if( prev->page == page->page && prev->offset + prev->length == page->offset &&
          prev->writable == page->writable && prev->contended == page->contended &&
          !strcmp( prev->source, page->source ) ) continue;
    }
    [pages addObject:@{ @"address": debugger_display_word( page->address, decimal ),
                        @"type": @(page->source), @"page": @(page->page),
                        @"writeable": page->writable ? @"Y" : @"N",
                        @"contended": page->contended ? @"Y" : @"N" }];
  }
  /* These panel fields are not part of the public register snapshot. Read
     them here while still stopped on the owner thread, never in receive. */
  NSDictionary *hardware = @{
    @"capabilities": @(libspectrum_machine_capabilities( machine_current->machine )),
    @"tstates": @(tstates), @"ula": @(ula_last_byte()),
    @"ay": @(machine_current->ay.current_register),
    @"mem128": @(machine_current->ram.last_byte),
    @"memPlus3": @(machine_current->ram.last_byte2),
    @"timexDEC": @(scld_last_dec.byte), @"timexHSR": @(scld_last_hsr),
    @"zxcf": settings_current.zxcf_active ? @(zxcf_last_memctl()) : [NSNull null]
  };
  NSDictionary *display = @{
    @"hardware": hardware,
    @"generation": @(stop->generation), @"decimal": @(decimal),
    @"registers": [NSData dataWithBytes:&stop->registers length:sizeof( stop->registers )],
    @"top": @(stop->instructions[0].address),
    @"instructions": [NSArray arrayWithArray:instructions], @"stack": [NSArray arrayWithArray:stack],
    @"breakpoints": [NSArray arrayWithArray:breakpoints], @"events": [NSArray arrayWithArray:events],
    @"pages": [NSArray arrayWithArray:pages]
  };
  dispatch_async( dispatch_get_main_queue(), ^{ receive( display ); } );
}

#endif
