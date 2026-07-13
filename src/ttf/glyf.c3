module font::ttf;
import std::collections::list;

const uint MAX_COMPOSITE_DEPTH = 8;

struct GlyphPoint {
	float x;
	float y;
	bool on_curve;
}

// Glyph outline in font units. Composite components are resolved and
// transformed, so points are always final coordinates.
struct Outline {
	GlyphPoint[] points;
	uint[] contour_ends; // end-exclusive point index per contour
	Allocator allocator;
}

// p' = (a*x + c*y + dx, b*x + d*y + dy)
struct Transform2 {
	float a;
	float b;
	float c;
	float d;
	float dx;
	float dy;
}

const Transform2 IDENTITY = { .a = 1, .b = 0, .c = 0, .d = 1, .dx = 0, .dy = 0 };

fn void Outline.free(&self) {
	if (self.allocator) {
		if (self.points.len > 0) alloc::free(self.allocator, self.points);
		if (self.contour_ends.len > 0) alloc::free(self.allocator, self.contour_ends);
		self.points = {};
		self.contour_ends = {};
	}
}

fn bool Outline.is_empty(&self) {
	return self.points.len == 0;
}

// Raw glyf record for one glyph; empty slice means no outline (e.g. space).
fn char[]? Sfnt.glyph_data(&self, uint glyph) {
	if (glyph >= self.num_glyphs) return INVALID~;
	sz start;
	sz end;
	if (self.index_to_loc_format == 1) {
		start = read_u32(self.loca, (sz)glyph * 4)!;
		end = read_u32(self.loca, (sz)glyph * 4 + 4)!;
	} else {
		start = (sz)read_u16(self.loca, (sz)glyph * 2)! * 2;
		end = (sz)read_u16(self.loca, (sz)glyph * 2 + 2)! * 2;
	}
	if (end < start || end > self.glyf.len) return TRUNCATED~;
	return self.glyf[start : end - start];
}

fn Outline? Sfnt.outline(&self, uint glyph, Allocator allocator = mem) {
	List{GlyphPoint} points;
	List{uint} ends;
	points.init(allocator);
	ends.init(allocator);
	defer points.free();
	defer ends.free();

	self.extract(glyph, &points, &ends, ttf::IDENTITY, 0)!;

	Outline outline;
	outline.allocator = allocator;
	if (points.len() > 0) {
		outline.points = alloc::new_array(allocator, GlyphPoint, points.len());
		foreach (i, p : points) outline.points[i] = p;
		outline.contour_ends = alloc::new_array(allocator, uint, ends.len());
		foreach (i, e : ends) outline.contour_ends[i] = e;
	}
	return outline;
}

fn void? Sfnt.extract(&self, uint glyph, List{GlyphPoint}* points, List{uint}* ends, Transform2 t, uint depth) {
	if (depth > MAX_COMPOSITE_DEPTH) return INVALID~;
	char[] g = self.glyph_data(glyph)!;
	if (g.len == 0) return; // no outline
	short contours = read_i16(g, 0)!;
	if (contours >= 0) {
		self.extract_simple(g, (uint)contours, points, ends, t)!;
	} else {
		self.extract_composite(g, points, ends, t, depth)!;
	}
}

fn void? Sfnt.extract_simple(&self, char[] g, uint contours, List{GlyphPoint}* points, List{uint}* ends, Transform2 t) {
	uint base = (uint)points.len();
	sz pos = 10;
	uint count = 0;
	for (uint k = 0; k < contours; k++) {
		ushort e = read_u16(g, pos)!;
		pos += 2;
		ends.push(base + e + 1);
		count = (uint)e + 1;
	}
	ushort instructions = read_u16(g, pos)!;
	pos += 2 + (sz)instructions;

	// Flags, run-length encoded. Scratch lists use the caller's allocator:
	// a nested @pool here would tear down growth reallocations of `points`
	// whenever the caller itself allocates from the temp allocator.
	List{char} flags;
	flags.init(points.allocator);
	defer flags.free();
	{
		while (flags.len() < count) {
			char f = read_u8(g, pos)!;
			pos++;
			flags.push(f);
			if ((f & 0x08) != 0) {
				char repeat = read_u8(g, pos)!;
				pos++;
				for (char r = 0; r < repeat && flags.len() < count; r++) flags.push(f);
			}
		}

		// X deltas, then Y deltas; both are cumulative
		List{int} xs;
		xs.init(points.allocator);
		defer xs.free();
		int x = 0;
		for (uint i = 0; i < count; i++) {
			char f = flags[i];
			if ((f & 0x02) != 0) {
				char d = read_u8(g, pos)!;
				pos++;
				x += (f & 0x10) != 0 ? (int)d : -(int)d;
			} else if ((f & 0x10) == 0) {
				x += read_i16(g, pos)!;
				pos += 2;
			}
			xs.push(x);
		}
		int y = 0;
		for (uint i = 0; i < count; i++) {
			char f = flags[i];
			if ((f & 0x04) != 0) {
				char d = read_u8(g, pos)!;
				pos++;
				y += (f & 0x20) != 0 ? (int)d : -(int)d;
			} else if ((f & 0x20) == 0) {
				y += read_i16(g, pos)!;
				pos += 2;
			}
			float px = (float)xs[i];
			float py = (float)y;
			points.push({
				.x = t.a * px + t.c * py + t.dx,
				.y = t.b * px + t.d * py + t.dy,
				.on_curve = (f & 0x01) != 0,
			});
		}
	}
}

fn void? Sfnt.extract_composite(&self, char[] g, List{GlyphPoint}* points, List{uint}* ends, Transform2 t, uint depth) {
	sz pos = 10;
	bool more = true;
	while (more) {
		ushort flags = read_u16(g, pos)!;
		ushort component = read_u16(g, pos + 2)!;
		pos += 4;
		more = (flags & 0x0020) != 0;

		float dx = 0;
		float dy = 0;
		if ((flags & 0x0001) != 0) {
			// Point-matching args (bit 1 unset) are not supported; offsets stay 0.
			if ((flags & 0x0002) != 0) {
				dx = (float)read_i16(g, pos)!;
				dy = (float)read_i16(g, pos + 2)!;
			}
			pos += 4;
		} else {
			if ((flags & 0x0002) != 0) {
				dx = (float)(ichar)read_u8(g, pos)!;
				dy = (float)(ichar)read_u8(g, pos + 1)!;
			}
			pos += 2;
		}

		float sa = 1;
		float sb = 0;
		float sc = 0;
		float sd = 1;
		if ((flags & 0x0008) != 0) {
			sa = f2dot14(read_i16(g, pos)!);
			sd = sa;
			pos += 2;
		} else if ((flags & 0x0040) != 0) {
			sa = f2dot14(read_i16(g, pos)!);
			sd = f2dot14(read_i16(g, pos + 2)!);
			pos += 4;
		} else if ((flags & 0x0080) != 0) {
			sa = f2dot14(read_i16(g, pos)!);
			sb = f2dot14(read_i16(g, pos + 2)!);
			sc = f2dot14(read_i16(g, pos + 4)!);
			sd = f2dot14(read_i16(g, pos + 6)!);
			pos += 8;
		}

		// Component transform applied first, then the parent transform.
		// Offsets are treated as unscaled (the MS-spec default).
		Transform2 combined = {
			.a = t.a * sa + t.c * sb,
			.b = t.b * sa + t.d * sb,
			.c = t.a * sc + t.c * sd,
			.d = t.b * sc + t.d * sd,
			.dx = t.a * dx + t.c * dy + t.dx,
			.dy = t.b * dx + t.d * dy + t.dy,
		};
		self.extract(component, points, ends, combined, depth + 1)!;
	}
}

fn float f2dot14(short v) @inline {
	return (float)v / 16384.0f;
}
