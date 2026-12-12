/* Linked only into the isolated test app by test_worker_execution.py. */
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>

#include <assert.h>
#include <math.h>

extern unsigned int spectrum_get_frame_count( void );

@interface PreferencesController : NSWindowController
@end
@interface EmulationSessionController : NSObject
+ (instancetype)instance;
- (void)cocoaBreak;
@end
@interface DebuggerController : NSWindowController
+ (instancetype)singleton;
- (void)debugger_cmd_evaluate:(id)sender;
- (void)debugger_done_step:(id)sender;
- (void)debugger_done_continue:(id)sender;
@end

/* Sample only on the core owner, after a successful turn. Deliver values,
   never emulator objects, to the main thread. */
static BOOL (*runTurn)(id, SEL, BOOL, unsigned long);
static unsigned int phase;
static BOOL audio;
static BOOL quitting;
static BOOL earlyBreak;

static NSWindow *
emulator_window( void )
{
  for( NSWindow *window in NSApp.windows )
    if( [window.frameAutosaveName isEqual:@"MainWindow"] ) return window;
  return nil;
}

static void
select_machine( NSString *name )
{
  PreferencesController *prefs = [[PreferencesController alloc] init];
  NSTimer *close = [NSTimer timerWithTimeInterval:0.3 repeats:NO block:^(NSTimer *timer) {
    [[NSUserDefaults standardUserDefaults] setObject:name forKey:@"machine"];
    [prefs.window performClose:nil];
  }];
  [[NSRunLoop currentRunLoop] addTimer:close forMode:NSModalPanelRunLoopMode];
  [prefs showWindow:nil];
}

static BOOL
observe_turn( id worker, SEL selector, BOOL frame, unsigned long budget )
{
  static unsigned int count, advanced;
  static double previous;
  unsigned int before = spectrum_get_frame_count();
  BOOL completed = runTurn( worker, selector, frame, budget );
  if( !completed ) return NO;
  assert( ![NSThread isMainThread] );
  double hz = 0.5 / [[worker valueForKey:@"timerInterval"] doubleValue];
  if( hz != previous ) {
    fprintf( stderr, "execution: first %.2f Hz turn budget=%lu frames=%u\n",
             hz, budget, spectrum_get_frame_count() - before );
    previous = hz;
    advanced = count = 0;
  }
  if( frame != audio ) return YES;
  assert( frame ? !budget : budget > 0 );
  advanced += spectrum_get_frame_count() - before;
  if( ++count < 20 || advanced < 8 ) return YES;
  unsigned int frames = advanced, turns = count;
  advanced = count = 0;
  dispatch_async( dispatch_get_main_queue(), ^{
    if( phase >= 3 || fabs( hz - ( phase == 1 ? 60 : 50 ) ) > 1 ) return;
    assert( emulator_window().visible );
    fprintf( stderr, "execution: %.2f Hz, %u %s turns, %u frames\n", hz,
             turns, frame ? "frame" : "budget", frames );
    if( frame ) assert( turns == frames );
    else assert( turns > frames );
    phase++;
    if( phase == 3 ) [[EmulationSessionController instance] cocoaBreak];
    else select_machine( phase == 1 ? @"48_ntsc" : @"48" );
  });
  return YES;
}

static void
check_panel( NSTimer *timer )
{
  static unsigned long long generation;
  static NSUInteger index;
  if( !earlyBreak && phase != 3 ) return;
  DebuggerController *panel = [DebuggerController singleton];
  if( earlyBreak ) {
    /* No frame can be published at a PC-zero stop. The window should be
       hidden initially, then appear without taking the debugger's focus. */
    if( !panel.window.visible ) return;
    NSWindow *window = emulator_window();
    assert( window );
    if( !phase ) {
      assert( !window.visible );
      phase = 1;
    }
    if( !window.visible ) return;
    assert( !window.keyWindow );
    fprintf( stderr, "execution: startup debugger fallback passed\n" );
    [timer invalidate];
    quitting = YES;
    [NSApp terminate:nil];
    return;
  }
  NSDictionary *display = [panel valueForKey:@"workerDisplay"];
  unsigned long long next = [display[@"generation"] unsignedLongLongValue];
  if( next <= generation ) return;
  generation = next;
  assert( panel.window.visible && !NSApp.modalWindow );
  assert( [[panel valueForKey:@"stack"] numberOfRows] == 20 );
  assert( [[panel valueForKey:@"dissasembly"] numberOfRows] == 20 );

  /* DI; LD (0x9000),A; NOP; LD A,(0x9000); JR -2. Only the two memory
     operations touch the watched location. */
  NSArray *setup = @[@"set 0x8000 0xf3", @"set 0x8001 0x32", @"set 0x8002 0",
    @"set 0x8003 0x90", @"set 0x8004 0", @"set 0x8005 0x3a", @"set 0x8006 0",
    @"set 0x8007 0x90", @"set 0x8008 0x18", @"set 0x8009 0xfe", @"set z80:pc 0x8000",
    @"tbreak write 0x9000", @"tbreak read 0x9000"];
  if( index < setup.count ) {
    [[panel valueForKey:@"entry"] setStringValue:setup[index++]];
    [panel debugger_cmd_evaluate:nil];
    return;
  }
  NSString *pc = [[panel valueForKey:@"PCText"] stringValue];
  NSUInteger stage = index++ - setup.count;
  NSArray *labels = @[@"setup", @"write", @"step", @"read"];
  NSArray *expected = @[@"0x8000", @"0x8004", @"0x8005", @"0x8008"];
  NSUInteger remaining[] = { 2, 1, 1, 0 };
  fprintf( stderr, "execution: %s PC=%s remaining=%lu\n",
           [labels[stage] UTF8String], pc.UTF8String, (unsigned long)[display[@"breakpoints"] count] );
  assert( [display[@"breakpoints"] count] == remaining[stage] );
  assert( [pc isEqual:expected[stage]] );
  if( stage == 1 ) {
    [panel debugger_done_step:nil];
  } else if( stage < 3 ) {
    [panel debugger_done_continue:nil];
  } else {
    [timer invalidate];
    quitting = YES;
    [NSApp terminate:nil];
  }
}

@interface WorkerExecutionProbe : NSObject
@end
@implementation WorkerExecutionProbe
+ (void)load
{
  audio = getenv( "FUSE_TEST_AUDIO" ) != NULL;
  earlyBreak = getenv( "FUSE_TEST_EARLY_BREAK" ) != NULL;
  Method method = class_getInstanceMethod( objc_getClass( "Emulator" ),
                                          @selector(runWorkerFrame:budget:) );
  assert( method );
  runTurn = (void *)method_setImplementation( method, (IMP)observe_turn );
  dispatch_async( dispatch_get_main_queue(), ^{
    [[NSNotificationCenter defaultCenter] addObserverForName:NSApplicationWillTerminateNotification
      object:nil queue:nil usingBlock:^(NSNotification *note) {
        assert( quitting );
        fprintf( stderr, "execution: stopped quit passed\n" );
      }];
    [NSTimer scheduledTimerWithTimeInterval:0.05 repeats:YES block:^(NSTimer *timer) {
      check_panel( timer );
    }];
  });
}
@end
