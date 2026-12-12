/* Keep the main queue blocked until the worker has freed all its stops. */
#include "config.h"
#undef NDEBUG
#include <assert.h>
#import "DebuggerDisplay.h"

int run_worker_debugger( int argc, char **argv );
static BOOL delivered;

void
send_worker_display( const worker_debugger_stop *stop )
{
  unsigned long long generation = stop->generation;
  libspectrum_word destination = stop->stack[0];
  libspectrum_dword clock = tstates;
  assert( ![NSThread isMainThread] );
  debugger_display_send( stop, NO, ^(NSDictionary *display) {
    processor registers;
    assert( [NSThread isMainThread] && !delivered );
    assert( [display[@"generation"] unsignedLongLongValue] == generation );
    [display[@"registers"] getBytes:&registers length:sizeof( registers )];
    assert( registers.pc.w == 0x8001 );
    assert( [display[@"hardware"][@"tstates"] unsignedIntValue] == clock );
    assert( display[@"hardware"][@"zxcf"] == [NSNull null] );
    assert( [display[@"instructions"][0][@"address"] isEqual:@"0x8001"] );
    assert( [display[@"stack"][19][@"destination"] unsignedShortValue] == destination );
    assert( [display[@"breakpoints"][0][@"condition"] length] );
    assert( [display[@"events"][0][@"type"] length] );
    assert( [display[@"pages"][0][@"type"] length] );
    delivered = YES;
  } );
}

int
legacy_lifecycle_test( int argc, char **argv )
{
  @autoreleasepool {
    dispatch_semaphore_t done = dispatch_semaphore_create( 0 );
    dispatch_async( dispatch_get_global_queue( QOS_CLASS_USER_INITIATED, 0 ), ^{
      @autoreleasepool {
        assert( !run_worker_debugger( argc, argv ) );
      }
      dispatch_semaphore_signal( done );
    } );
    assert( !dispatch_semaphore_wait( done, dispatch_time( DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC ) ) );
    dispatch_release( done );
    assert( !delivered );
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:2];
    while( !delivered && [limit timeIntervalSinceNow] > 0 )
      [[NSRunLoop mainRunLoop] runMode:NSDefaultRunLoopMode beforeDate:limit];
    assert( delivered );
  }
  return 0;
}
