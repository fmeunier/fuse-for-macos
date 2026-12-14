/* Private backing store for a single presentation of Settings. */
#import <Foundation/Foundation.h>

@interface SettingsDraft : NSObject

/* Pass the immutable projection of the paused worker's settings. */
- (instancetype)initWithValues:(NSDictionary *)values;
@property (nonatomic, readonly) NSUserDefaults *store;

/* Only keys in the opening projection can become proposed edits. */
- (NSDictionary *)changes;
- (void)resetToValues:(NSDictionary *)values;
- (void)discard;

@end
