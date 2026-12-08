/* FuseEZXTests.m: Native integration tests for read-only EmuZWin snapshots
   Copyright (c) 2026 Fredrick Meunier

   This program is free software; you can redistribute it and/or modify
   it under the terms of the GNU General Public License as published by
   the Free Software Foundation; either version 2 of the License, or
   (at your option) any later version.

   This program is distributed in the hope that it will be useful,
   but WITHOUT ANY WARRANTY; without even the implied warranty of
   MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
   GNU General Public License for more details.

   You should have received a copy of the GNU General Public License along
   with this program; if not, write to the Free Software Foundation, Inc.,
   51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
*/

#import <XCTest/XCTest.h>

#include <string.h>

#include <libspectrum.h>

#import "FuseQuickLookImage.h"
#import "FuseQuickLookPreview.h"
#import "FuseQuickLookThumbnail.h"
#import "LibspectrumMetadataImporter.h"

static NSString * const ezx_content_type = @"net.sourceforge.projects.fuse-emulator.ezx";

@interface FuseEZXTests : XCTestCase
{
  libspectrum_error_function_t previous_error_function;
}
@end

@implementation FuseEZXTests

- (void)setUp
{
  [super setUp];
  previous_error_function = libspectrum_error_function;
  XCTAssertEqual( libspectrum_init(), LIBSPECTRUM_ERROR_NONE );
}

- (void)tearDown
{
  /* Importer initialization installs a process-wide error callback. */
  libspectrum_error_function = previous_error_function;
  [super tearDown];
}

- (NSURL*)sourceURL:(NSString*)relative_path
{
  NSString *root = [[[NSString stringWithUTF8String:__FILE__]
                     stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
  return [NSURL fileURLWithPath:[root stringByAppendingPathComponent:relative_path]];
}

- (NSArray<NSString*>*)snapshotFixtures
{
  return @[@"tests/fixtures/screen.ezx", @"tests/fixtures/screen-packed.ezx"];
}

- (NSData*)expectedScreen
{
  NSMutableData *data = [NSMutableData dataWithLength:6912];
  unsigned char *bytes = [data mutableBytes];
  memset( bytes, 0xaa, 6144 );
  memset( bytes + 6144, 0x47, 768 );
  return data;
}

- (NSDictionary*)plistAtPath:(NSString*)path
{
  NSDictionary *plist = [NSDictionary dictionaryWithContentsOfURL:[self sourceURL:path]];
  XCTAssertNotNil( plist );
  return plist;
}

- (NSDictionary*)ezxDeclarationInPlist:(NSDictionary*)plist key:(NSString*)key
{
  for( NSDictionary *declaration in [plist objectForKey:key] ) {
    if( [[declaration objectForKey:@"UTTypeIdentifier"] isEqual:ezx_content_type] )
      return declaration;
  }
  XCTFail( @"Missing EZX type declaration in %@", key );
  return nil;
}

- (void)test_plain_and_compressed_ezx_decode_snapshot_state
{
  for( NSString *path in [self snapshotFixtures] ) {
    NSURL *url = [self sourceURL:path];
    NSData *data = [NSData dataWithContentsOfURL:url];
    libspectrum_id_t type;
    libspectrum_class_t file_class;
    libspectrum_snap *snap = libspectrum_snap_alloc();
    libspectrum_error error;

    XCTAssertNotNil( data );
    error = libspectrum_identify_file_with_class( &type, &file_class,
      [[url path] fileSystemRepresentation], [data bytes], [data length] );
    XCTAssertEqual( error, LIBSPECTRUM_ERROR_NONE );
    XCTAssertEqual( type, LIBSPECTRUM_ID_SNAPSHOT_EZX );
    XCTAssertEqual( file_class, LIBSPECTRUM_CLASS_SNAPSHOT );

    error = libspectrum_snap_read( snap, [data bytes], [data length],
      LIBSPECTRUM_ID_UNKNOWN, [[url path] fileSystemRepresentation] );
    XCTAssertEqual( error, LIBSPECTRUM_ERROR_NONE );
    if( !error ) {
      XCTAssertEqual( libspectrum_snap_machine( snap ), LIBSPECTRUM_MACHINE_48 );
      XCTAssertEqual( libspectrum_snap_pc( snap ), 0 );
      XCTAssertEqual( libspectrum_snap_sp( snap ), 0xfffe );
      XCTAssertTrue( libspectrum_snap_custom_rom( snap ) );
      XCTAssertEqual( libspectrum_snap_custom_rom_pages( snap ), 1 );
      XCTAssertNotEqual( libspectrum_snap_pages( snap, 5 ), NULL );
      if( libspectrum_snap_pages( snap, 5 ) ) {
        XCTAssertEqualObjects( [NSData dataWithBytes:libspectrum_snap_pages( snap, 5 )
                                             length:6912], [self expectedScreen] );
      }
    }
    libspectrum_snap_free( snap );
  }
}

- (void)test_ezx_snapshots_extract_expected_screen
{
  for( NSString *path in [self snapshotFixtures] ) {
    FuseQuickLookImage *image = [[[FuseQuickLookImage alloc]
      initWithContentsOfURL:[self sourceURL:path]] autorelease];
    NSBitmapImageRep *bitmap = [image bitmapImageRep];

    XCTAssertEqual( [image libspectrumClass], LIBSPECTRUM_CLASS_SNAPSHOT );
    XCTAssertEqual( [image imageKind], FUSE_QUICKLOOK_IMAGE_SCR );
    XCTAssertEqualObjects( [image imageData], [self expectedScreen] );
    XCTAssertNotNil( bitmap );
    XCTAssertEqual( [bitmap pixelsWide], 256 );
    XCTAssertEqual( [bitmap pixelsHigh], 192 );
    for( NSInteger x = 0; x < 2; x++ ) {
      NSColor *color = [[bitmap colorAtX:x y:0]
        colorUsingColorSpace:[NSColorSpace deviceRGBColorSpace]];
      CGFloat expected = x ? 0.0 : 1.0;
      XCTAssertEqualWithAccuracy( [color redComponent], expected, 0.01 );
      XCTAssertEqualWithAccuracy( [color greenComponent], expected, 0.01 );
      XCTAssertEqualWithAccuracy( [color blueComponent], expected, 0.01 );
    }
  }
}

- (void)test_ezx_snapshots_produce_preview_and_thumbnail
{
  for( NSString *path in [self snapshotFixtures] ) {
    FuseQuickLookImage *image = [[[FuseQuickLookImage alloc]
      initWithContentsOfURL:[self sourceURL:path]] autorelease];
    FuseQuickLookPreview *preview = [[[FuseQuickLookPreview alloc]
      initWithQuickLookImage:image] autorelease];
    FuseQuickLookThumbnail *thumbnail = [[[FuseQuickLookThumbnail alloc]
      initWithQuickLookImage:image] autorelease];
    NSBitmapImageRep *preview_bitmap = [NSBitmapImageRep
      imageRepWithData:[preview previewData]];

    XCTAssertEqual( [preview previewKind], FUSE_QUICKLOOK_PREVIEW_IMAGE_DATA );
    XCTAssertEqualObjects( [preview contentTypeIdentifier], @"public.png" );
    XCTAssertEqual( [preview contentSize].width, 256.0 );
    XCTAssertEqual( [preview contentSize].height, 192.0 );
    XCTAssertEqual( [preview_bitmap pixelsWide], 256 );
    XCTAssertEqual( [preview_bitmap pixelsHigh], 192 );
    XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_BITMAP );
    XCTAssertEqual( [thumbnail canvasSize].width, 256.0 );
    XCTAssertEqual( [thumbnail canvasSize].height, 192.0 );
    XCTAssertEqual( [[thumbnail bitmapImageRep] pixelsWide], 256 );
    XCTAssertEqual( [[thumbnail bitmapImageRep] pixelsHigh], 192 );
  }
}

- (void)test_ezx_snapshots_produce_matching_machine_metadata
{
  NSDictionary *plain_attributes = nil;
  for( NSString *path in [self snapshotFixtures] ) {
    NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
    LibspectrumMetadataImporter *importer = [[[LibspectrumMetadataImporter alloc]
      initWithFilename:[[self sourceURL:path] path] andAttributes:attributes] autorelease];
    NSArray *machines;

    XCTAssertTrue( [importer processFile] );
    machines = [attributes objectForKey:@"net_sourceforge_projects_fuse_emulator_Machines"];
    XCTAssertEqual( [machines count], 1u );
    XCTAssertTrue( [[machines firstObject] hasPrefix:[NSString stringWithUTF8String:
      libspectrum_machine_name( LIBSPECTRUM_MACHINE_48 )]] );
    if( plain_attributes ) XCTAssertEqualObjects( attributes, plain_attributes );
    else plain_attributes = attributes;
  }
}

- (void)test_truncated_ezx_has_no_preview_thumbnail_or_metadata
{
  NSURL *url = [self sourceURL:@"tests/fixtures/truncated.ezx"];
  FuseQuickLookImage *image = [[[FuseQuickLookImage alloc]
    initWithContentsOfURL:url] autorelease];
  FuseQuickLookPreview *preview = [[[FuseQuickLookPreview alloc]
    initWithQuickLookImage:image] autorelease];
  FuseQuickLookThumbnail *thumbnail = [[[FuseQuickLookThumbnail alloc]
    initWithQuickLookImage:image] autorelease];
  NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
  LibspectrumMetadataImporter *importer = [[[LibspectrumMetadataImporter alloc]
    initWithFilename:[url path] andAttributes:attributes] autorelease];

  XCTAssertEqual( [image libspectrumClass], LIBSPECTRUM_CLASS_SNAPSHOT );
  XCTAssertNil( [image imageData] );
  XCTAssertEqual( [preview previewKind], FUSE_QUICKLOOK_PREVIEW_NONE );
  XCTAssertNil( [preview previewData] );
  XCTAssertEqual( [thumbnail thumbnailKind], FUSE_QUICKLOOK_THUMBNAIL_NONE );
  XCTAssertNil( [thumbnail bitmapImageRep] );
  XCTAssertFalse( [importer processFile] );
  XCTAssertEqual( [attributes count], 0u );
}

- (void)test_ezx_document_and_type_declarations_are_consistent
{
  NSDictionary *app = [self plistAtPath:@"Info-Fuse.plist"];
  NSDictionary *exported = [self ezxDeclarationInPlist:app key:@"UTExportedTypeDeclarations"];
  NSDictionary *importer = [self plistAtPath:@"plugins/FuseImporter/Info.plist"];
  NSDictionary *imported = [self ezxDeclarationInPlist:importer key:@"UTImportedTypeDeclarations"];
  NSUInteger document_count = 0;

  if( !exported || !imported ) return;
  for( NSDictionary *declaration in @[exported, imported] ) {
    XCTAssertEqualObjects( [declaration objectForKey:@"UTTypeConformsTo"],
      @[@"net.sourceforge.projects.fuse-emulator.Snapshot"] );
    XCTAssertEqualObjects( [[declaration objectForKey:@"UTTypeTagSpecification"]
      objectForKey:@"public.filename-extension"], @[@"ezx"] );
  }
  XCTAssertEqualObjects( [exported objectForKey:@"UTTypeDescription"],
                         [imported objectForKey:@"UTTypeDescription"] );
  for( NSDictionary *document in [app objectForKey:@"CFBundleDocumentTypes"] ) {
    if( [[document objectForKey:@"LSItemContentTypes"] containsObject:ezx_content_type] ) {
      document_count++;
      XCTAssertEqualObjects( [document objectForKey:@"CFBundleTypeRole"], @"Viewer" );
      XCTAssertEqualObjects( [document objectForKey:@"CFBundleTypeExtensions"], (@[@"ezx", @"EZX"]) );
    }
  }
  XCTAssertEqual( document_count, 1u );
}

- (void)test_ezx_content_type_is_supported_by_all_plugins
{
  NSDictionary *importer = [self plistAtPath:@"plugins/FuseImporter/Info.plist"];
  NSDictionary *document = [[importer objectForKey:@"CFBundleDocumentTypes"] firstObject];
  XCTAssertTrue( [[document objectForKey:@"LSItemContentTypes"] containsObject:ezx_content_type] );

  for( NSString *path in @[@"plugins/FusePreviewExtension/Info.plist",
                          @"plugins/FuseThumbnailExtension/Info.plist"] ) {
    NSDictionary *plist = [self plistAtPath:path];
    NSDictionary *extension = [plist objectForKey:@"NSExtension"];
    NSDictionary *attributes = [extension objectForKey:@"NSExtensionAttributes"];
    XCTAssertTrue( [[attributes objectForKey:@"QLSupportedContentTypes"] containsObject:ezx_content_type] );
  }
}

@end
