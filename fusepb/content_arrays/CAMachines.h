/* CAMachines.h: Object encapsulating libspectrum machines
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

#import <Cocoa/Cocoa.h>

@interface Machine : NSObject <NSCoding>
{
    NSString *name;
    int type;
}

/* Immutable registered metadata, independent of the active machine. */
- (instancetype)initWithIdentifier:(NSString *)identifier name:(NSString *)label
                              type:(int)machineType timex:(BOOL)timex
                      capabilities:(int)capabilities index:(NSUInteger)index;
+ (void)installCatalogue:(NSArray<Machine *> *)catalogue;
+ (NSArray<Machine *> *)allMachines;
+ (Machine *)machineForIdentifier:(NSString *)identifier;
+ (Machine *)machineForName:(NSString *)theName;
+ (Machine *)machineForType:(int)theType;
@property (readonly, getter=machineName) NSString *name;
@property (readonly, getter=machineType) int type;
@property (readonly) NSString *identifier;
@property (readonly) BOOL timex;
@property (readonly) int capabilities;
@property (readonly) NSUInteger catalogueIndex;

- (id)copyWithZone:(NSZone *)zone;
- (id)valueForUndefinedKey:(NSString *)key;
@end
