/* SettingsDraft.m: isolate eager AppStorage and nested editor writes. */
#import "SettingsDraft.h"

@implementation SettingsDraft {
  NSString *domain;
  NSDictionary *original;
}

- (instancetype)initWithValues:(NSDictionary *)values
{
  self = [super init];
  if( self ) {
    NSAssert( [NSThread isMainThread], @"Create Settings drafts on the main thread" );
    original = [values copy];
    domain = [[@"org.fuse-emulator.settings-draft-" stringByAppendingString:
                 [[NSUUID UUID] UUIDString]] copy];
    _store = [[NSUserDefaults alloc] initWithSuiteName:domain];
    if( !_store ) {
      [self release];
      return nil;
    }
    /* Registration defaults can be shared between suites. Seed only this
       private domain; never register the user's current values globally. */
    [_store setPersistentDomain:original forName:domain];
  }
  return self;
}

- (NSDictionary *)changes
{
  NSAssert( [NSThread isMainThread], @"Read Settings drafts on the main thread" );
  NSMutableDictionary *edits = [NSMutableDictionary dictionary];
  for( NSString *key in original ) {
    id value = [_store objectForKey:key];
    if( value && ![value isEqual:original[key]] ) edits[key] = value;
  }
  return [NSDictionary dictionaryWithDictionary:edits];
}

- (void)resetToValues:(NSDictionary *)values
{
  NSAssert( [NSThread isMainThread], @"Reset Settings drafts on the main thread" );
  for( NSString *key in original ) {
    id value = values[key];
    if( value && ![value isEqual:[_store objectForKey:key]] )
      [_store setObject:value forKey:key];
  }
}

- (void)discard
{
  NSAssert( [NSThread isMainThread], @"Discard Settings drafts on the main thread" );
  [_store removePersistentDomainForName:domain];
  [_store release];
  _store = nil;
}

- (void)dealloc
{
  [self discard];
  [original release];
  [domain release];
  [super dealloc];
}

@end
