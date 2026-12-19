/* RecordingState.h: copied Cocoa recording observations
   Copyright (c) 2026 Fredrick Meunier

   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.

   This program is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
   GNU General Public License for more details.

   You should have received a copy of the GNU General Public License along
   with this program; if not, write to the Free Software Foundation, Inc.,
   51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
*/

#import <Foundation/Foundation.h>

/* Zero means unavailable, not idle. No live engine objects cross the bridge. */
typedef NS_OPTIONS( NSUInteger, RecordingState ) {
  RecordingReady = 1 << 0,
  RecordingRZXPlayback = 1 << 1,
  RecordingRZXWriting = 1 << 2,
  RecordingCompetition = 1 << 3,
  RecordingMovieActive = 1 << 4,
  RecordingMoviePaused = 1 << 5,
  RecordingRZXActive = RecordingRZXPlayback | RecordingRZXWriting
};
