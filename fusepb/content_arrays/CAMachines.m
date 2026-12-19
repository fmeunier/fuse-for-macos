/* CAMachines.m: Object encapsulating libspectrum machines
   Copyright (c) 2005 Fredrick Meunier

   $Id$

   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.

   This program is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
   GNU General Public License for more details.

   You should have received a copy of the GNU General Public License
   along with this program; if not, write to the Free Software
   Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA 02111-1307 USA

   Author contact information:

   E-mail: pak21-fuse@srcf.ucam.org

*/

#import "CAMachines.h"

static NSArray<Machine *> *machines;

@implementation Machine

- (instancetype)initWithIdentifier:(NSString *)identifier name:(NSString *)label
                              type:(int)machineType timex:(BOOL)timex
                      capabilities:(int)capabilities index:(NSUInteger)index
{
  if( ( self = [super init] ) ) {
    _identifier = [identifier copy];
    name = [label copy];
    type = machineType;
    _timex = timex;
    _capabilities = capabilities;
    _catalogueIndex = index;
  }
  return self;
}

+ (void)installCatalogue:(NSArray<Machine *> *)catalogue
{
  NSAssert( NSThread.isMainThread, @"Install machine choices on AppKit" );
  NSArray *previous = machines;
  machines = [catalogue copy];
  [previous release];
}

+ (NSArray<Machine *> *)allMachines
{
  return machines ?: @[];
}

+ (Machine *)machineForIdentifier:(NSString *)identifier
{
  for( Machine *machine in machines )
    if( [machine.identifier isEqual:identifier] ) return machine;
  return nil;
}

// Retrieve machine with given name from 'allMachines'
// (see NSCoding methods).
+ (Machine *)machineForName:(NSString *)theName
{
  NSEnumerator *machineEnumerator = [[Machine allMachines] objectEnumerator];
  Machine *machine;
  while ((machine = [machineEnumerator nextObject])) {
    if ([[machine machineName] isEqual:theName]) {
      return machine;			
    }
  }
  return nil;
}

// Retrieve machine with given type from 'allMachines'
// (see NSCoding methods).
+ (Machine *)machineForType:(int)theType
{
  NSEnumerator *machineEnumerator = [[Machine allMachines] objectEnumerator];
  Machine *machine;
  while ((machine = [machineEnumerator nextObject])) {
    if (theType == [machine machineType]) {
      return machine;			
    }
  }
  return nil;
}


/*
 NSCoding methods
 To encode, simply save 'type'; on decode, replace self with
 the existing instance from 'allMachines' with the same type
 */
- (void)encodeWithCoder:(NSCoder *)encoder
{
  if ( [encoder allowsKeyedCoding] ) {
    [encoder encodeInt: type forKey:@"priority"];
  } else {
    [encoder encodeValueOfObjCType:@encode(int) at:&type];
  }
}

- (id)initWithCoder:(NSCoder *)decoder
{
  int theType = 0;
  if ( [decoder allowsKeyedCoding] ) {
    theType = [decoder decodeIntForKey:@"type"];
  } else {
    [decoder decodeValueOfObjCType:@encode(int) at:&type];
  }
  [self autorelease];
  // returning "static" object from init method -- ensure retain count maintained
  return [[Machine machineForType:theType] retain];
}


// Accessors
@synthesize name;
@synthesize type;

- (void)dealloc
{
  [_identifier release];
  [name release];
  [super dealloc];
}

- (id)copyWithZone:(NSZone *)zone
{
  [self retain];
  return self;
}

- (id)valueForUndefinedKey:(NSString *)key
{
  fprintf(stderr,"Undefined key:'%s'\n",[key UTF8String]);
  return nil;
}

@end
