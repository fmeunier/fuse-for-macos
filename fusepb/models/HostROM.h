/* HostROM.h: synchronous Cocoa ROM acquisition for the Fuse host API. */
#ifndef FUSE_COCOA_HOST_ROM_H
#define FUSE_COCOA_HOST_ROM_H

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "fuse-host.h"

/* The host callback has no slot or size argument. Resolve each slot with
   its own policy before exposing the bytes under a logical name. */
typedef struct {
  const char *bundled_name;
  size_t length;
  size_t alternate_length; /* Interface 1 accepts both 8K and 16K. */
} cocoa_rom_slot;

static inline int
cocoa_read_rom( const char *path, const cocoa_rom_slot *slot, int custom,
                fuse_host_rom *rom )
{
  struct stat info;
  unsigned char *bytes = NULL;
  size_t length, offset = 0;
  int fd = open( path, O_RDONLY | O_NONBLOCK | O_CLOEXEC );
  if( fd < 0 ) return 1;
  if( fstat( fd, &info ) || !S_ISREG( info.st_mode ) || info.st_size <= 0 ||
      ( (uint64_t)info.st_size != slot->length &&
        (uint64_t)info.st_size != slot->alternate_length ) ) goto fail;

  length = (size_t)info.st_size;
  bytes = malloc( length );
  if( !bytes ) goto fail;
  while( offset < length ) {
    ssize_t count = read( fd, bytes + offset, length - offset );
    if( count < 0 && errno == EINTR ) continue;
    if( count <= 0 ) goto fail;
    offset += count;
  }
  close( fd );
  *rom = (fuse_host_rom){ bytes, length, custom, bytes, free };
  return 0;

fail:
  close( fd );
  free( bytes );
  return 1;
}

/* Relative names are bundle resources, never relative to the process cwd.
   A custom file is tried first; a failed or wrong-sized override must not
   change the saved preference or mark the bundled fallback as custom. */
static inline int
cocoa_resolve_rom( const char *resources, const cocoa_rom_slot *slot,
                   const char *configured, fuse_host_rom *rom )
{
  char path[PATH_MAX];
  const char *name;
  int custom, length;

  *rom = (fuse_host_rom){ 0 };
  if( !resources || resources[0] != '/' || !slot || !slot->bundled_name ||
      !*slot->bundled_name || !slot->length ) return 1;
  custom = configured && *configured && strcmp( configured, slot->bundled_name );
  for( ; custom >= 0; custom-- ) {
    name = custom ? configured : slot->bundled_name;
    if( name[0] != '/' ) {
      const char *part = name;
      while( part ) {
        if( !strcmp( part, ".." ) || !strncmp( part, "../", 3 ) ) break;
        part = strchr( part, '/' );
        if( part ) part++;
      }
      if( part ) continue;
      length = snprintf( path, sizeof( path ), "%s/%s", resources, name );
      if( length < 0 || (size_t)length >= sizeof( path ) ) continue;
      name = path;
    }
    if( !cocoa_read_rom( name, slot, custom, rom ) ) return 0;
  }
  return 1;
}

#endif
