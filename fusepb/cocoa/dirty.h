/*
------------------------------------------------------------
	Fixed Rate Pig - a fixed logic frame rate demo
------------------------------------------------------------
 * Copyright (C) 2004 David Olofson <david@olofson.net>
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program; if not, write to the Free Software Foundation,
 * Inc., 51 Franklin Street, Fifth Floor, Boston, MA 02110-1301 USA.
 *
 * Contact author for permission if you want to use this
 * software, or work derived from it, under other terms.
 */

#ifndef	PIG_DIRTY_H
#define	PIG_DIRTY_H

typedef struct PIG_rect
{
	int x;
	int y;
	int w;
	int h;
} PIG_rect;

/* A table of dirtyrects for one display page */
typedef struct PIG_dirtytable
{
	int		size;	/* Table size */
	PIG_rect	*rects;	/* Table of rects */
	int		count;	/* # of rects currently used */
	int		best;	/* Merge testing starts here! */
} PIG_dirtytable;


PIG_dirtytable *pig_dirty_open(int size);
void pig_dirty_close(PIG_dirtytable *pdt);

/* Add rectangle 'dr' to table 'pdt' */
void pig_dirty_add(PIG_dirtytable *pdt, PIG_rect *dr);

/* Copy table 'from' into 'pdt' */
void pig_dirty_copy(PIG_dirtytable **pdt, PIG_dirtytable *from);

/* Merge table 'from' into 'pdt' */
void pig_dirty_merge(PIG_dirtytable *pdt, PIG_dirtytable *from);

/* Extend 'to' to a new rect that includes both 'from' and 'to' */
void pig_mergerect(PIG_rect *from, PIG_rect *to);

/* Clip 'to' into a rect that is the intersection of 'from' and 'to' */
void pig_intersectrect(PIG_rect *from, PIG_rect *to);

#endif /* PIG_DIRTY_H */
