/* Commands shared by the Cocoa menu and emulator worker. */
#ifndef COCOA_LOGGING_COMMAND_H
#define COCOA_LOGGING_COMMAND_H

#import <Foundation/Foundation.h>

typedef NS_ENUM( NSInteger, LoggingCommand ) {
  LoggingStartProfile,
  LoggingFinishProfile,
  LoggingStartPSG,
  LoggingStopPSG
};

#endif
