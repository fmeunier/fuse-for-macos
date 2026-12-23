/* FuseQuickLookThumbnailTests.m: Tests for shared Quick Look thumbnails
   Copyright (c) 2026 Fredrick Meunier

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
   Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
*/

#import <XCTest/XCTest.h>

#import "FuseQuickLookImage.h"
#import "FuseQuickLookDrawing.h"
#import "FuseQuickLookThumbnail.h"

@interface FuseQuickLookThumbnailTests : XCTestCase
@end

@implementation FuseQuickLookThumbnailTests

- (NSBitmapImageRep*)bitmapImageRepWithContentsOfURL:(NSURL*)url
{
  NSImage *image;
  NSData *tiff_data;

  image = [[[NSImage alloc] initWithContentsOfURL:url] autorelease];
  XCTAssertNotNil( image );

  tiff_data = [image TIFFRepresentation];
  XCTAssertNotNil( tiff_data );

  return [[[NSBitmapImageRep alloc] initWithData:tiff_data] autorelease];
}

- (NSData*)renderedPixelDataForImage:(CGImageRef)image
                             sourceSize:(NSSize)source_size
                            contextSize:(CGSize)context_size
{
  NSMutableData *pixel_data;
  CGColorSpaceRef color_space;
  CGContextRef context;
  size_t bytes_per_row;

  bytes_per_row = (size_t)context_size.width * 4;
  pixel_data = [NSMutableData dataWithLength:bytes_per_row * (size_t)context_size.height];

  color_space = CGColorSpaceCreateWithName( kCGColorSpaceSRGB );
  context = CGBitmapContextCreate( [pixel_data mutableBytes],
                                   (size_t)context_size.width,
                                   (size_t)context_size.height,
                                   8,
                                   bytes_per_row,
                                   color_space,
                                   kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big );
  CGColorSpaceRelease( color_space );

  CGContextClearRect( context, CGRectMake( 0, 0, context_size.width, context_size.height ) );
  fuse_quicklook_draw_image( context, context_size, source_size, image );
  CGContextRelease( context );

  return pixel_data;
}

- (NSData*)renderedPixelDataForImage:(CGImageRef)image
                             sourceSize:(NSSize)source_size
                            contextSize:(CGSize)context_size
                           backingScale:(CGFloat)backing_scale
{
  NSMutableData *pixel_data;
  CGColorSpaceRef color_space;
  CGContextRef context;
  size_t pixel_width;
  size_t pixel_height;
  size_t bytes_per_row;

  pixel_width = (size_t)( context_size.width * backing_scale );
  pixel_height = (size_t)( context_size.height * backing_scale );
  bytes_per_row = pixel_width * 4;
  pixel_data = [NSMutableData dataWithLength:bytes_per_row * pixel_height];

  color_space = CGColorSpaceCreateWithName( kCGColorSpaceSRGB );
  context = CGBitmapContextCreate( [pixel_data mutableBytes],
                                   pixel_width,
                                   pixel_height,
                                   8,
                                   bytes_per_row,
                                   color_space,
                                   kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big );
  CGColorSpaceRelease( color_space );

  CGContextScaleCTM( context, backing_scale, backing_scale );
  CGContextClearRect( context, CGRectMake( 0, 0, context_size.width, context_size.height ) );
  fuse_quicklook_draw_image( context, context_size, source_size, image );
  CGContextRelease( context );

  return pixel_data;
}

- (NSBitmapImageRep*)renderedBitmapForImage:(CGImageRef)image
                                 sourceSize:(NSSize)source_size
                                contextSize:(CGSize)context_size
{
  NSData *pixel_data;
  NSBitmapImageRep *bitmap;
  unsigned char *planes[5];

  pixel_data = [self renderedPixelDataForImage:image
                                    sourceSize:source_size
                                   contextSize:context_size];
  planes[0] = (unsigned char *)[pixel_data bytes];
  planes[1] = NULL;
  planes[2] = NULL;
  planes[3] = NULL;
  planes[4] = NULL;

  bitmap = [[[NSBitmapImageRep alloc]
               initWithBitmapDataPlanes:planes
               pixelsWide:(NSInteger)context_size.width
               pixelsHigh:(NSInteger)context_size.height
               bitsPerSample:8
               samplesPerPixel:4
               hasAlpha:YES
               isPlanar:NO
               colorSpaceName:NSDeviceRGBColorSpace
               bytesPerRow:(NSInteger)context_size.width * 4
               bitsPerPixel:32] autorelease];

  return bitmap;
}

- (CGImageRef)newOrientationFixtureImage
{
  CGColorSpaceRef color_space;
  CGContextRef context;
  CGImageRef image;
  unsigned char pixels[] = {
    255, 0, 0, 255,   255, 0, 0, 255,   0, 255, 0, 255,   0, 255, 0, 255,
    255, 0, 0, 255,   255, 0, 0, 255,   0, 255, 0, 255,   0, 255, 0, 255,
    0, 0, 255, 255,   0, 0, 255, 255,   255, 255, 0, 255, 255, 255, 0, 255,
    0, 0, 255, 255,   0, 0, 255, 255,   255, 255, 0, 255, 255, 255, 0, 255,
  };

  color_space = CGColorSpaceCreateWithName( kCGColorSpaceSRGB );
  context = CGBitmapContextCreate( pixels, 4, 4, 8, 16, color_space,
                                   kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big );
  CGColorSpaceRelease( color_space );
  image = CGBitmapContextCreateImage( context );
  CGContextRelease( context );

  return image;
}

- (void)assertPixelData:(NSData*)pixel_data
                atWidth:(size_t)width
                      x:(size_t)x
                      y:(size_t)y
                      r:(unsigned char)r
                      g:(unsigned char)g
                      b:(unsigned char)b
                      a:(unsigned char)a
{
  const unsigned char *bytes;
  size_t offset;

  bytes = [pixel_data bytes];
  offset = ( y * width + x ) * 4;

  XCTAssertEqual( bytes[offset], r );
  XCTAssertEqual( bytes[offset + 1], g );
  XCTAssertEqual( bytes[offset + 2], b );
  XCTAssertEqual( bytes[offset + 3], a );
}

- (void)assertBitmap:(NSBitmapImageRep*)bitmap matchesReferenceAtPoints:(NSArray<NSValue*>*)points tolerance:(CGFloat)tolerance
{
  NSBitmapImageRep *reference;
  NSUInteger i;

  reference = [self bitmapImageRepWithContentsOfURL:[self fixtureURL:@"deps/fuse/lib/keyboard.png"]];
  XCTAssertNotNil( reference );

  for( i = 0; i < [points count]; i++ ) {
    CGPoint point;
    NSInteger actual_x;
    NSInteger actual_y;
    NSInteger expected_x;
    NSInteger expected_y;
    NSColor *actual;
    NSColor *expected;

    point = [[points objectAtIndex:i] pointValue];
    actual_x = (NSInteger)( point.x * ( [bitmap pixelsWide] - 1 ) );
    actual_y = (NSInteger)( point.y * ( [bitmap pixelsHigh] - 1 ) );
    expected_x = (NSInteger)( point.x * ( [reference pixelsWide] - 1 ) );
    expected_y = (NSInteger)( point.y * ( [reference pixelsHigh] - 1 ) );

    actual = [[bitmap colorAtX:actual_x y:actual_y] colorUsingColorSpace:[NSColorSpace deviceRGBColorSpace]];
    expected = [[reference colorAtX:expected_x y:expected_y] colorUsingColorSpace:[NSColorSpace deviceRGBColorSpace]];

    XCTAssertNotNil( actual );
    XCTAssertNotNil( expected );
    XCTAssertEqualWithAccuracy( [actual redComponent], [expected redComponent], tolerance );
    XCTAssertEqualWithAccuracy( [actual greenComponent], [expected greenComponent], tolerance );
    XCTAssertEqualWithAccuracy( [actual blueComponent], [expected blueComponent], tolerance );
  }
}

- (NSURL*)fixtureURL:(NSString*)relative_path
{
  NSString *source_file;
  NSString *fusepb_root;
  NSString *path;

  source_file = [NSString stringWithUTF8String:__FILE__];
  fusepb_root = [[source_file stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
  path = [[fusepb_root stringByAppendingPathComponent:relative_path] stringByStandardizingPath];

  return [NSURL fileURLWithPath:path];
}

- (FuseQuickLookThumbnail*)thumbnailForFixture:(NSString*)relative_path
{
  FuseQuickLookImage *image;

  image = [[[FuseQuickLookImage alloc]
             initWithContentsOfURL:[self fixtureURL:relative_path]] autorelease];

  return [[[FuseQuickLookThumbnail alloc] initWithQuickLookImage:image] autorelease];
}

- (void)test_scr_file_produces_bitmap_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;

  thumbnail = [self thumbnailForFixture:@"deps/fuse/lib/keyboard.scr"];
  bitmap = [thumbnail bitmapImageRep];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
  XCTAssertNotNil( bitmap );
  XCTAssertEqual( [bitmap pixelsWide], 256 );
  XCTAssertEqual( [bitmap pixelsHigh], 192 );
}

- (void)test_snapshot_file_produces_bitmap_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;

  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/plus3.z80"];
  bitmap = [thumbnail bitmapImageRep];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
  XCTAssertNotNil( bitmap );
  XCTAssertEqual( [bitmap pixelsWide], 256 );
  XCTAssertEqual( [bitmap pixelsHigh], 192 );
}

- (void)test_tzx_without_art_returns_no_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;

  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/turbo-zeropilot.tzx"];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNil( [thumbnail imageData] );
}

- (void)test_tzx_with_embedded_inlay_returns_image_data_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSData *image_data;

  thumbnail = [self thumbnailForFixture:@"tests/fixtures/keyboard-inlay.tzx"];
  image_data = [thumbnail imageData];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_IMAGE_DATA );
  XCTAssertNotNil( image_data );
  XCTAssertTrue( [image_data length] > 4 );
  XCTAssertEqual( ((const unsigned char *)[image_data bytes])[0], 0xff );
  XCTAssertEqual( ((const unsigned char *)[image_data bytes])[1], 0xd8 );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNotNil( [thumbnail image] );
}

- (void)test_scr_file_canvas_size_is_standard_spectrum_resolution
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  thumbnail = [self thumbnailForFixture:@"deps/fuse/lib/keyboard.scr"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width, 256.0 );
  XCTAssertEqual( canvas_size.height, 192.0 );
}

- (void)test_snapshot_canvas_size_is_standard_spectrum_resolution
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/plus3.z80"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width, 256.0 );
  XCTAssertEqual( canvas_size.height, 192.0 );
}

- (void)test_tape_without_art_has_zero_canvas_size
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/turbo-zeropilot.tzx"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width, 0.0 );
  XCTAssertEqual( canvas_size.height, 0.0 );
}

- (void)test_tzx_with_embedded_inlay_canvas_size_matches_image_dimensions
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  thumbnail = [self thumbnailForFixture:@"tests/fixtures/keyboard-inlay.tzx"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width, 541.0 );
  XCTAssertEqual( canvas_size.height, 201.0 );
}

- (void)test_szx_snapshot_produces_bitmap_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;

  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/random.szx"];
  bitmap = [thumbnail bitmapImageRep];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
  XCTAssertNotNil( bitmap );
  XCTAssertEqual( [bitmap pixelsWide], 256 );
  XCTAssertEqual( [bitmap pixelsHigh], 192 );
}

- (void)test_szx_snapshot_canvas_size_is_standard_spectrum_resolution
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/random.szx"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width, 256.0 );
  XCTAssertEqual( canvas_size.height, 192.0 );
}

- (void)test_empty_szx_snapshot_produces_bitmap_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;

  /* Minimal 48K SZX with an all-zero (blank) screen — still a valid snapshot */
  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/empty.szx"];
  bitmap = [thumbnail bitmapImageRep];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
  XCTAssertNotNil( bitmap );
  XCTAssertEqual( [bitmap pixelsWide], 256 );
  XCTAssertEqual( [bitmap pixelsHigh], 192 );
}

- (void)test_empty_szx_snapshot_canvas_size_is_standard_spectrum_resolution
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* Minimal 48K SZX with an all-zero screen — canvas size still 256x192 */
  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/empty.szx"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width, 256.0 );
  XCTAssertEqual( canvas_size.height, 192.0 );
}

- (void)test_tc2048_szx_snapshot_produces_bitmap_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;

  /* TC2048 SZX snapshot — exercises process_snap_timex via snapshot file.
     With all-zero registers the standard 256x192 screen is produced. */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/tc2048.szx"];
  bitmap = [thumbnail bitmapImageRep];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
  XCTAssertNotNil( bitmap );
  XCTAssertEqual( [bitmap pixelsWide], 256 );
  XCTAssertEqual( [bitmap pixelsHigh], 192 );
}

- (void)test_tc2048_szx_snapshot_canvas_size_is_standard_spectrum_resolution
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* TC2048 SZX snapshot — canvas size should be the standard 256x192 */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/tc2048.szx"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width, 256.0 );
  XCTAssertEqual( canvas_size.height, 192.0 );
}

- (void)test_mdr_file_produces_no_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;

  /* Microdrive cartridge with no SCREEN$ code file */
  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/writeprotected.mdr"];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNil( [thumbnail imageData] );
}

- (void)test_mdr_canvas_size_is_zero_without_screen
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* MDR with no SCREEN$ code file — canvas size should be zero */
  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/writeprotected.mdr"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  0.0 );
  XCTAssertEqual( canvas_size.height, 0.0 );
}

- (void)test_tap_canvas_size_is_zero_without_screen
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* Plain TAP containing a BASIC program — no loading screen, canvas size should be zero */
  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/standard-tap.tap"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  0.0 );
  XCTAssertEqual( canvas_size.height, 0.0 );
}

- (void)test_mdr_file_with_screen_produces_bitmap_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;

  /* Microdrive cartridge containing a SCREEN$ code file */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/test.mdr"];
  bitmap = [thumbnail bitmapImageRep];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
  XCTAssertNotNil( bitmap );
  XCTAssertEqual( [bitmap pixelsWide], 256 );
  XCTAssertEqual( [bitmap pixelsHigh], 192 );
}

- (void)test_mdr_file_with_screen_canvas_size_is_standard_spectrum_resolution
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* Microdrive cartridge containing a SCREEN$ code file */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/test.mdr"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width, 256.0 );
  XCTAssertEqual( canvas_size.height, 192.0 );
}

- (void)test_tap_file_with_no_screen_produces_no_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;

  /* Plain TAP containing a BASIC program — no loading screen */
  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/standard-tap.tap"];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNil( [thumbnail imageData] );
}

- (void)test_tap_with_screen_produces_bitmap_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;

  /* TAP file containing a 6912-byte data block — standard Spectrum screen */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/tap-with-screen.tap"];
  bitmap = [thumbnail bitmapImageRep];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
  XCTAssertNotNil( bitmap );
  XCTAssertEqual( [bitmap pixelsWide], 256 );
  XCTAssertEqual( [bitmap pixelsHigh], 192 );
}

- (void)test_tap_with_screen_canvas_size_is_standard_spectrum_resolution
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* TAP file with a SCREEN$-sized data block — canvas should be standard 256×192 */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/tap-with-screen.tap"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  256.0 );
  XCTAssertEqual( canvas_size.height, 192.0 );
}

- (void)test_pzx_canvas_size_is_zero_without_screen
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* PZX tape with no loading screen — canvas size should be zero */
  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/pzx-archive-info-tags.pzx"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  0.0 );
  XCTAssertEqual( canvas_size.height, 0.0 );
}

- (void)test_pzx_file_with_no_screen_produces_no_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;

  /* PZX tape with no embedded loading screen */
  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/pzx-archive-info-tags.pzx"];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNil( [thumbnail imageData] );
}

- (void)test_trd_canvas_size_is_zero_without_screen
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* TRD disk image — disk types have no canvas */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.trd"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  0.0 );
  XCTAssertEqual( canvas_size.height, 0.0 );
}

- (void)test_trd_file_produces_no_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;

  /* TRD disk image — disk types yield no thumbnail */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.trd"];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNil( [thumbnail imageData] );
}

- (void)test_scl_canvas_size_is_zero_without_screen
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* SCL disk archive — disk types have no canvas */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.scl"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  0.0 );
  XCTAssertEqual( canvas_size.height, 0.0 );
}

- (void)test_scl_file_produces_no_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;

  /* SCL disk archive — disk types yield no thumbnail */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.scl"];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNil( [thumbnail imageData] );
}

- (void)test_dsk_canvas_size_is_zero_without_screen
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* Plus3 DSK disk image — disk types have no canvas */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.dsk"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  0.0 );
  XCTAssertEqual( canvas_size.height, 0.0 );
}

- (void)test_dsk_file_produces_no_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;

  /* Plus3 DSK disk image — disk types yield no thumbnail */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.dsk"];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNil( [thumbnail imageData] );
}

- (void)test_empty_z80_snapshot_produces_bitmap_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;

  /* Minimal 48K Z80 v2 snapshot with an all-zero screen — still a valid snapshot */
  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/empty.z80"];
  bitmap = [thumbnail bitmapImageRep];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
  XCTAssertNotNil( bitmap );
  XCTAssertEqual( [bitmap pixelsWide], 256 );
  XCTAssertEqual( [bitmap pixelsHigh], 192 );
}

- (void)test_empty_z80_snapshot_canvas_size_is_standard_spectrum_resolution
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* Minimal 48K Z80 v2 snapshot — canvas size is always 256x192 for snapshots */
  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/empty.z80"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  256.0 );
  XCTAssertEqual( canvas_size.height, 192.0 );
}

- (void)test_empty_sna_snapshot_produces_bitmap_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;

  /* Minimal 48K SNA snapshot with an all-zero screen — still a valid snapshot */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.sna"];
  bitmap = [thumbnail bitmapImageRep];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
  XCTAssertNotNil( bitmap );
  XCTAssertEqual( [bitmap pixelsWide], 256 );
  XCTAssertEqual( [bitmap pixelsHigh], 192 );
}

- (void)test_empty_sna_snapshot_canvas_size_is_standard_spectrum_resolution
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* Minimal 48K SNA snapshot — canvas size is always 256x192 for snapshots */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.sna"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  256.0 );
  XCTAssertEqual( canvas_size.height, 192.0 );
}

- (void)test_invalid_szx_produces_no_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;

  /* Truncated SZX (only 17 bytes — valid magic, no body) — must fail gracefully */
  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/invalid.szx"];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNil( [thumbnail imageData] );
}

- (void)test_invalid_szx_canvas_size_is_zero
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* Truncated SZX — parse failure should yield a zero canvas */
  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/invalid.szx"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  0.0 );
  XCTAssertEqual( canvas_size.height, 0.0 );
}

- (void)test_csw_canvas_size_is_zero_without_screen
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* CSW tape with no loading screen — canvas size should be zero */
  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/empty.csw"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  0.0 );
  XCTAssertEqual( canvas_size.height, 0.0 );
}

- (void)test_csw_tape_produces_no_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;

  /* CSW (Compressed Square Wave) tape — tape types with no loading screen yield no thumbnail */
  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/empty.csw"];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNil( [thumbnail imageData] );
}

- (void)test_rzx_canvas_size_is_zero
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* RZX recording with no extractable snap — canvas size should be zero */
  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/invalid-repeat-frame.rzx"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  0.0 );
  XCTAssertEqual( canvas_size.height, 0.0 );
}

- (void)test_rzx_recording_produces_no_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;

  /* RZX with invalid repeat frame — no extractable snap, no thumbnail */
  thumbnail = [self thumbnailForFixture:@"deps/libspectrum/test/invalid-repeat-frame.rzx"];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNil( [thumbnail imageData] );
}

- (void)test_thumbnail_context_size_matches_requested_maximum_size
{
  CGSize context_size;

  context_size = fuse_quicklook_context_size( CGSizeMake( 128, 128 ),
                                              NSMakeSize( 256, 192 ) );

  XCTAssertEqual( context_size.width, 128.0 );
  XCTAssertEqual( context_size.height, 128.0 );
}

- (void)test_thumbnail_draw_rect_fills_matching_aspect_context
{
  CGRect draw_rect;

  draw_rect = fuse_quicklook_draw_rect( CGSizeMake( 128, 96 ),
                                        NSMakeSize( 256, 192 ) );

  XCTAssertEqual( draw_rect.origin.x, 0.0 );
  XCTAssertEqual( draw_rect.origin.y, 0.0 );
  XCTAssertEqual( draw_rect.size.width, 128.0 );
  XCTAssertEqual( draw_rect.size.height, 96.0 );
}

- (void)test_thumbnail_draw_image_fills_returned_canvas
{
  CGImageRef source;
  NSData *rendered;

  source = [self newOrientationFixtureImage];
  rendered = [self renderedPixelDataForImage:source
                                  sourceSize:NSMakeSize( 4, 4 )
                                 contextSize:CGSizeMake( 40, 40 )];
  CGImageRelease( source );

  [self assertPixelData:rendered atWidth:40 x:0 y:39 r:0 g:0 b:255 a:255];
  [self assertPixelData:rendered atWidth:40 x:39 y:39 r:255 g:255 b:0 a:255];
  [self assertPixelData:rendered atWidth:40 x:0 y:0 r:255 g:0 b:0 a:255];
  [self assertPixelData:rendered atWidth:40 x:39 y:0 r:0 g:255 b:0 a:255];
}

- (void)test_thumbnail_draw_image_fills_scaled_quicklook_canvas
{
  CGImageRef source;
  NSData *rendered;

  source = [self newOrientationFixtureImage];
  rendered = [self renderedPixelDataForImage:source
                                  sourceSize:NSMakeSize( 4, 4 )
                                 contextSize:CGSizeMake( 40, 40 )
                                backingScale:2.0];
  CGImageRelease( source );

  [self assertPixelData:rendered atWidth:80 x:0 y:79 r:0 g:0 b:255 a:255];
  [self assertPixelData:rendered atWidth:80 x:79 y:79 r:255 g:255 b:0 a:255];
  [self assertPixelData:rendered atWidth:80 x:0 y:0 r:255 g:0 b:0 a:255];
  [self assertPixelData:rendered atWidth:80 x:79 y:0 r:0 g:255 b:0 a:255];
}

- (void)test_thumbnail_draw_image_uses_live_context_bounds
{
  CGImageRef source;
  NSMutableData *pixel_data;
  CGColorSpaceRef color_space;
  CGContextRef context;
  size_t bytes_per_row;

  source = [self newOrientationFixtureImage];
  bytes_per_row = 80 * 4;
  pixel_data = [NSMutableData dataWithLength:bytes_per_row * 80];

  color_space = CGColorSpaceCreateWithName( kCGColorSpaceSRGB );
  context = CGBitmapContextCreate( [pixel_data mutableBytes], 80, 80, 8,
                                   bytes_per_row, color_space,
                                   kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big );
  CGColorSpaceRelease( color_space );

  CGContextClearRect( context, CGRectMake( 0, 0, 80, 80 ) );
  XCTAssertTrue( fuse_quicklook_draw_image( context, CGSizeMake( 40, 40 ),
                                            NSMakeSize( 4, 4 ), source ) );
  CGContextRelease( context );
  CGImageRelease( source );

  [self assertPixelData:pixel_data atWidth:80 x:0 y:79 r:0 g:0 b:255 a:255];
  [self assertPixelData:pixel_data atWidth:80 x:79 y:79 r:255 g:255 b:0 a:255];
  [self assertPixelData:pixel_data atWidth:80 x:0 y:0 r:255 g:0 b:0 a:255];
  [self assertPixelData:pixel_data atWidth:80 x:79 y:0 r:0 g:255 b:0 a:255];
}

- (void)test_thumbnail_draw_image_preserves_orientation
{
  CGImageRef source;
  NSData *rendered;

  source = [self newOrientationFixtureImage];
  rendered = [self renderedPixelDataForImage:source
                                  sourceSize:NSMakeSize( 4, 4 )
                                 contextSize:CGSizeMake( 40, 40 )];
  CGImageRelease( source );

  [self assertPixelData:rendered atWidth:40 x:5 y:35 r:0 g:0 b:255 a:255];
  [self assertPixelData:rendered atWidth:40 x:35 y:35 r:255 g:255 b:0 a:255];
  [self assertPixelData:rendered atWidth:40 x:5 y:5 r:255 g:0 b:0 a:255];
  [self assertPixelData:rendered atWidth:40 x:35 y:5 r:0 g:255 b:0 a:255];
}

- (void)test_thumbnail_draw_image_matches_scr_fixture_orientation
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;
  NSBitmapImageRep *rendered;

  thumbnail = [self thumbnailForFixture:@"deps/fuse/lib/keyboard.scr"];
  bitmap = [thumbnail bitmapImageRep];
  XCTAssertNotNil( bitmap );

  rendered = [self renderedBitmapForImage:[bitmap CGImage]
                               sourceSize:NSMakeSize( [bitmap pixelsWide], [bitmap pixelsHigh] )
                              contextSize:CGSizeMake( [bitmap pixelsWide], [bitmap pixelsHigh] )];

  [self assertBitmap:rendered
 matchesReferenceAtPoints:@[
   [NSValue valueWithPoint:NSMakePoint( 0.03, 0.97 )],
   [NSValue valueWithPoint:NSMakePoint( 0.92, 0.85 )],
   [NSValue valueWithPoint:NSMakePoint( 0.11, 0.18 )],
   [NSValue valueWithPoint:NSMakePoint( 0.95, 0.14 )],
 ]
             tolerance:0.25];
}

- (void)test_thumbnail_draw_image_matches_tzx_fixture_orientation
{
  FuseQuickLookThumbnail *thumbnail;
  NSImage *image;
  NSBitmapImageRep *bitmap;
  NSData *tiff_data;
  NSBitmapImageRep *rendered;

  thumbnail = [self thumbnailForFixture:@"tests/fixtures/keyboard-inlay.tzx"];
  image = [thumbnail image];
  XCTAssertNotNil( image );

  tiff_data = [image TIFFRepresentation];
  XCTAssertNotNil( tiff_data );
  bitmap = [[[NSBitmapImageRep alloc] initWithData:tiff_data] autorelease];
  XCTAssertNotNil( bitmap );

  rendered = [self renderedBitmapForImage:[bitmap CGImage]
                               sourceSize:NSMakeSize( [bitmap pixelsWide], [bitmap pixelsHigh] )
                              contextSize:CGSizeMake( [bitmap pixelsWide], [bitmap pixelsHigh] )];

  [self assertBitmap:rendered
 matchesReferenceAtPoints:@[
   [NSValue valueWithPoint:NSMakePoint( 0.03, 0.97 )],
   [NSValue valueWithPoint:NSMakePoint( 0.92, 0.85 )],
   [NSValue valueWithPoint:NSMakePoint( 0.11, 0.18 )],
   [NSValue valueWithPoint:NSMakePoint( 0.95, 0.14 )],
 ]
             tolerance:0.18];
}


- (void)test_opd_canvas_size_is_zero_without_screen
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* Opus Discovery disk image — disk types have no canvas */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.opd"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  0.0 );
  XCTAssertEqual( canvas_size.height, 0.0 );
}

- (void)test_opd_file_produces_no_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;

  /* Opus Discovery disk image — disk types yield no thumbnail */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.opd"];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNil( [thumbnail imageData] );
}

- (void)test_mgt_canvas_size_is_zero_without_screen
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* DISCiPLE/+D MGT disk image — disk types have no canvas */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.mgt"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  0.0 );
  XCTAssertEqual( canvas_size.height, 0.0 );
}

- (void)test_mgt_file_produces_no_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;

  /* DISCiPLE/+D MGT disk image — disk types yield no thumbnail */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.mgt"];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNil( [thumbnail imageData] );
}

- (void)test_hdf_canvas_size_is_zero_without_screen
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* HDF hard disk image — hard disk types have no canvas */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.hdf"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  0.0 );
  XCTAssertEqual( canvas_size.height, 0.0 );
}

- (void)test_hdf_file_produces_no_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;

  /* HDF hard disk image — hard disk types yield no thumbnail */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.hdf"];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNil( [thumbnail imageData] );
}

- (void)test_dck_canvas_size_is_zero_without_screen
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* Timex DCK cartridge image — cartridge types have no canvas */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.dck"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  0.0 );
  XCTAssertEqual( canvas_size.height, 0.0 );
}

- (void)test_dck_file_produces_no_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;

  /* Timex DCK cartridge image — cartridge types yield no thumbnail */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.dck"];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNil( [thumbnail imageData] );
}

- (void)test_img_canvas_size_is_zero_without_screen
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* PlusD/DISCiPLE .img disk image — disk types have no canvas */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.img"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  0.0 );
  XCTAssertEqual( canvas_size.height, 0.0 );
}

- (void)test_img_file_produces_no_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;

  /* PlusD/DISCiPLE .img disk image — disk types yield no thumbnail */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.img"];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNil( [thumbnail imageData] );
}

- (void)test_opu_canvas_size_is_zero_without_screen
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* Opus Discovery .opu disk image — disk types have no canvas */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.opu"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  0.0 );
  XCTAssertEqual( canvas_size.height, 0.0 );
}

- (void)test_opu_file_produces_no_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;

  /* Opus Discovery .opu disk image — disk types yield no thumbnail */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.opu"];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNil( [thumbnail imageData] );
}

- (void)test_d80_canvas_size_is_zero_without_screen
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* Didaktik D80/D40 disk image — disk types have no canvas */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.d80"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  0.0 );
  XCTAssertEqual( canvas_size.height, 0.0 );
}

- (void)test_d80_file_produces_no_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;

  /* Didaktik D80/D40 disk image — disk types yield no thumbnail */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.d80"];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNil( [thumbnail imageData] );
}

- (void)test_timex_hicolour_scr_produces_bitmap_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;

  /* Timex HiColour .scr (12288 bytes) — renders as a 256x192 bitmap thumbnail */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/timex-hicolour.scr"];
  bitmap = [thumbnail bitmapImageRep];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
  XCTAssertNotNil( bitmap );
  XCTAssertEqual( [bitmap pixelsWide], 256 );
  XCTAssertEqual( [bitmap pixelsHigh], 192 );
}

- (void)test_timex_hicolour_scr_canvas_size_is_standard_spectrum_resolution
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* Timex HiColour .scr (12288 bytes) — canvas is 256x192 */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/timex-hicolour.scr"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  256.0 );
  XCTAssertEqual( canvas_size.height, 192.0 );
}

- (void)test_timex_hires_scr_produces_bitmap_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;

  /* Timex HiRes .scr (12289 bytes) — renders as a 512x384 bitmap thumbnail */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/timex-hires.scr"];
  bitmap = [thumbnail bitmapImageRep];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
  XCTAssertNotNil( bitmap );
  XCTAssertEqual( [bitmap pixelsWide], 512 );
  XCTAssertEqual( [bitmap pixelsHigh], 384 );
}

- (void)test_timex_hires_scr_canvas_size_is_hires_resolution
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* Timex HiRes .scr (12289 bytes) — canvas is 512x384 */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/timex-hires.scr"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  512.0 );
  XCTAssertEqual( canvas_size.height, 384.0 );
}

- (void)test_mlt_multicolour_screen_produces_bitmap_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;

  /* MLT (MultiColour) .mlt (12288 bytes) — renders as a 256x192 bitmap thumbnail */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/test.mlt"];
  bitmap = [thumbnail bitmapImageRep];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
  XCTAssertNotNil( bitmap );
  XCTAssertEqual( [bitmap pixelsWide], 256 );
  XCTAssertEqual( [bitmap pixelsHigh], 192 );
}

- (void)test_mlt_multicolour_screen_canvas_size_is_standard_spectrum_resolution
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* MLT (MultiColour) .mlt — canvas is 256x192, same as a standard Spectrum screen */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/test.mlt"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  256.0 );
  XCTAssertEqual( canvas_size.height, 192.0 );
}

- (void)test_rom_canvas_size_is_zero_without_screen
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* Interface 2 ROM cartridge image — cartridge types have no canvas */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.rom"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  0.0 );
  XCTAssertEqual( canvas_size.height, 0.0 );
}

- (void)test_rom_file_produces_no_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;

  /* Interface 2 ROM cartridge image — cartridge types yield no thumbnail */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/empty.rom"];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertNil( [thumbnail imageData] );
}

- (void)test_tzx_turbo_block_with_screen_produces_bitmap_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;

  /* TZX with a turbo-speed block containing a SCREEN$-sized payload */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/tzx-with-turbo-screen.tzx"];
  bitmap = [thumbnail bitmapImageRep];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
  XCTAssertNotNil( bitmap );
  XCTAssertEqual( [bitmap pixelsWide], 256 );
  XCTAssertEqual( [bitmap pixelsHigh], 192 );
}

- (void)test_tzx_turbo_block_with_screen_canvas_size_is_standard_spectrum_resolution
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* TZX turbo block with SCREEN$-sized payload — canvas must be 256×192 */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/tzx-with-turbo-screen.tzx"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  256.0 );
  XCTAssertEqual( canvas_size.height, 192.0 );
}

- (void)test_se_szx_snapshot_produces_bitmap_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;

  /* SE machine SZX snapshot — exercises process_snap_se code path.
     With out_128_memoryport=0 the screen is read from page 5. */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/se.szx"];
  bitmap = [thumbnail bitmapImageRep];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
  XCTAssertNotNil( bitmap );
  XCTAssertEqual( [bitmap pixelsWide], 256 );
  XCTAssertEqual( [bitmap pixelsHigh], 192 );
}

- (void)test_se_szx_snapshot_canvas_size_is_standard_spectrum_resolution
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* SE machine SZX snapshot — canvas size should be the standard 256x192 */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/se.szx"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  256.0 );
  XCTAssertEqual( canvas_size.height, 192.0 );
}

- (void)test_plus2_page7_szx_snapshot_produces_bitmap_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;

  /* 128k SZX snapshot with out_128_memoryport bit 3 set — exercises the
     page-7 branch of process_snap_sinclair128. */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/plus2-page7.szx"];
  bitmap = [thumbnail bitmapImageRep];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
  XCTAssertNotNil( bitmap );
  XCTAssertEqual( [bitmap pixelsWide], 256 );
  XCTAssertEqual( [bitmap pixelsHigh], 192 );
}

- (void)test_plus2_page7_szx_snapshot_canvas_size_is_standard_spectrum_resolution
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* 128k SZX snapshot with page-7 screen — canvas size should be standard 256x192 */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/plus2-page7.szx"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  256.0 );
  XCTAssertEqual( canvas_size.height, 192.0 );
}

- (void)test_tc2048_hicolour_szx_snapshot_produces_bitmap_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;

  /* TC2048 SZX with SCLD dec=0x02 (HiColour) — exercises the HICOLOUR branch
     of process_snap_timex:inPage: via a snapshot file. */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/tc2048-hicolour.szx"];
  bitmap = [thumbnail bitmapImageRep];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
  XCTAssertNotNil( bitmap );
  XCTAssertEqual( [bitmap pixelsWide], 256 );
  XCTAssertEqual( [bitmap pixelsHigh], 192 );
}

- (void)test_tc2048_hicolour_szx_snapshot_canvas_size_is_standard_spectrum_resolution
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* TC2048 HiColour SZX snapshot — canvas size should be standard 256x192 */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/tc2048-hicolour.szx"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  256.0 );
  XCTAssertEqual( canvas_size.height, 192.0 );
}

- (void)test_tc2048_hires_szx_snapshot_produces_bitmap_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;

  /* TC2048 SZX with SCLD dec=0x04 (HiRes) — exercises the HIRES branch of
     process_snap_timex:inPage: via a snapshot file.  Canvas is 512x384. */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/tc2048-hires.szx"];
  bitmap = [thumbnail bitmapImageRep];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
  XCTAssertNotNil( bitmap );
  XCTAssertEqual( [bitmap pixelsWide], 512 );
  XCTAssertEqual( [bitmap pixelsHigh], 384 );
}

- (void)test_tc2048_hires_szx_snapshot_canvas_size_is_hires_resolution
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* TC2048 HiRes SZX snapshot — canvas size should be 512x384 */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/tc2048-hires.szx"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  512.0 );
  XCTAssertEqual( canvas_size.height, 384.0 );
}

- (void)test_plus2_szx_snapshot_produces_bitmap_thumbnail
{
  FuseQuickLookThumbnail *thumbnail;
  NSBitmapImageRep *bitmap;

  /* 128k / Plus2 SZX snapshot — exercises process_snap_sinclair128 code path.
     With out_128_memoryport=0 (bit 3 clear) the screen is read from RAM page 5. */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/plus2.szx"];
  bitmap = [thumbnail bitmapImageRep];

  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
  XCTAssertNotNil( bitmap );
  XCTAssertEqual( [bitmap pixelsWide], 256 );
  XCTAssertEqual( [bitmap pixelsHigh], 192 );
}

- (void)test_plus2_szx_snapshot_canvas_size_is_standard_spectrum_resolution
{
  FuseQuickLookThumbnail *thumbnail;
  NSSize canvas_size;

  /* 128k / Plus2 SZX snapshot — canvas size should be the standard 256x192 */
  thumbnail = [self thumbnailForFixture:@"tests/fixtures/plus2.szx"];
  canvas_size = [thumbnail canvasSize];

  XCTAssertEqual( canvas_size.width,  256.0 );
  XCTAssertEqual( canvas_size.height, 192.0 );
}
@end
