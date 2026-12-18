/* Poke Finder actions shared by the native panel and emulator worker. */
#ifndef COCOA_POKE_FINDER_COMMAND_H
#define COCOA_POKE_FINDER_COMMAND_H

#import <Foundation/Foundation.h>

typedef NS_ENUM( NSInteger, PokeFinderCommand ) {
  PokeFinderOpen,
  PokeFinderReset,
  PokeFinderExact,
  PokeFinderIncremented,
  PokeFinderDecremented
};

#endif
