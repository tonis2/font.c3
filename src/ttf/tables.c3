module font::ttf;

faultdef TRUNCATED,
         UNSUPPORTED,
         MISSING_TABLE,
         INVALID;

const uint SFNT_TRUETYPE = 0x00010000;
const uint SFNT_APPLE    = 0x74727565; // 'true'
const uint SFNT_OTTO     = 0x4f54544f; // 'OTTO' — CFF outlines, unsupported
const uint SFNT_TTC      = 0x74746366; // 'ttcf' — collection, first font is used

const uint TAG_HEAD = 0x68656164;
const uint TAG_HHEA = 0x68686561;
const uint TAG_MAXP = 0x6d617870;
const uint TAG_HMTX = 0x686d7478;
const uint TAG_LOCA = 0x6c6f6361;
const uint TAG_GLYF = 0x676c7966;
const uint TAG_CMAP = 0x636d6170;
const uint TAG_KERN = 0x6b65726e;

// Parsed sfnt: table slices borrow from the font file bytes, which must
// outlive the Sfnt.
struct Sfnt {
	char[] hmtx;
	char[] loca;
	char[] glyf;
	char[] cmap; // chosen cmap subtable, from its format field to table end
	char[] kern; // format-0 horizontal pair array, empty when absent
	ushort cmap_format;
	ushort kern_pairs;
	ushort units_per_em;
	ushort num_glyphs;
	ushort num_hmetrics;
	short index_to_loc_format;
	short ascent;
	short descent;
	short line_gap;
}

// Bounds-checked big-endian reads; the endian conversion itself is
// std::core::bitorder (unaligned-safe loads via the *BE bitstructs).
fn char? read_u8(char[] d, sz at) @inline {
	if (at >= d.len) return TRUNCATED~;
	return d[at];
}

fn ushort? read_u16(char[] d, sz at) @inline {
	if (at + 2 > d.len) return TRUNCATED~;
	return bitorder::read(d[at..], UShortBE);
}

fn short? read_i16(char[] d, sz at) @inline {
	if (at + 2 > d.len) return TRUNCATED~;
	return bitorder::read(d[at..], ShortBE);
}

fn uint? read_u32(char[] d, sz at) @inline {
	if (at + 4 > d.len) return TRUNCATED~;
	return bitorder::read(d[at..], UIntBE);
}

fn Sfnt? parse(char[] data) {
	uint version = read_u32(data, 0)!;
	sz dir = 0;
	if (version == SFNT_TTC) {
		dir = read_u32(data, 12)!;
		version = read_u32(data, dir)!;
	}
	if (version == SFNT_OTTO) return UNSUPPORTED~;
	if (version != SFNT_TRUETYPE && version != SFNT_APPLE) return INVALID~;

	ushort num_tables = read_u16(data, dir + 4)!;
	char[] head;
	char[] hhea;
	char[] maxp;
	char[] hmtx;
	char[] loca;
	char[] glyf;
	char[] cmap;
	char[] kern;
	for (sz i = 0; i < num_tables; i++) {
		sz record = dir + 12 + i * 16;
		uint tag = read_u32(data, record)!;
		sz offset = read_u32(data, record + 8)!;
		sz length = read_u32(data, record + 12)!;
		if (offset + length > data.len) return TRUNCATED~;
		char[] slice = data[offset : length];
		switch (tag) {
			case TAG_HEAD: head = slice;
			case TAG_HHEA: hhea = slice;
			case TAG_MAXP: maxp = slice;
			case TAG_HMTX: hmtx = slice;
			case TAG_LOCA: loca = slice;
			case TAG_GLYF: glyf = slice;
			case TAG_CMAP: cmap = slice;
			case TAG_KERN: kern = slice;
			default: break;
		}
	}
	if (head.len < 52 || hhea.len < 36 || maxp.len < 6) return MISSING_TABLE~;
	if (glyf.len == 0 || cmap.len == 0) return MISSING_TABLE~;

	if (read_u32(head, 12)! != 0x5f0f3cf5) return INVALID~;

	Sfnt s;
	s.units_per_em = read_u16(head, 18)!;
	if (s.units_per_em == 0) return INVALID~;
	s.index_to_loc_format = read_i16(head, 50)!;
	if (s.index_to_loc_format != 0 && s.index_to_loc_format != 1) return INVALID~;

	s.num_glyphs = read_u16(maxp, 4)!;
	s.ascent = read_i16(hhea, 4)!;
	s.descent = read_i16(hhea, 6)!;
	s.line_gap = read_i16(hhea, 8)!;
	s.num_hmetrics = read_u16(hhea, 34)!;
	if (s.num_hmetrics == 0 || s.num_hmetrics > s.num_glyphs) return INVALID~;

	if (hmtx.len < (sz)s.num_hmetrics * 4 + ((sz)s.num_glyphs - s.num_hmetrics) * 2) return TRUNCATED~;
	sz loca_entry = s.index_to_loc_format == 1 ? 4 : 2;
	if (loca.len < ((sz)s.num_glyphs + 1) * loca_entry) return TRUNCATED~;

	s.hmtx = hmtx;
	s.loca = loca;
	s.glyf = glyf;
	s.pick_cmap(cmap)!;
	if (kern.len > 0) s.pick_kern(kern);
	return s;
}

// Chooses the best Unicode subtable: any format 12 wins over any format 4.
fn void? Sfnt.pick_cmap(&self, char[] table) {
	ushort count = read_u16(table, 2)!;
	int best = 0;
	for (sz i = 0; i < count; i++) {
		ushort platform = read_u16(table, 4 + i * 8)!;
		sz offset = read_u32(table, 8 + i * 8)!;
		if (platform != 0 && platform != 3) continue;
		ushort format = read_u16(table, offset) ?? 0;
		int score;
		switch (format) {
			case 12: score = 2;
			case 4: score = 1;
			default: score = 0;
		}
		if (score > best) {
			self.cmap = table[offset..];
			self.cmap_format = format;
			best = score;
		}
	}
	if (best == 0) return UNSUPPORTED~;
}

fn uint Sfnt.glyph_index(&self, uint codepoint) {
	switch (self.cmap_format) {
		case 4: return lookup_fmt4(self.cmap, codepoint) ?? 0;
		case 12: return lookup_fmt12(self.cmap, codepoint) ?? 0;
		default: return 0;
	}
}

fn uint? lookup_fmt4(char[] t, uint cp) {
	if (cp > 0xffff) return 0;
	ushort segx2 = read_u16(t, 6)!;
	if (segx2 < 2) return 0;
	sz seg_count = segx2 / 2;
	sz ends = 14;
	sz starts = ends + segx2 + 2;
	sz deltas = starts + segx2;
	sz ranges = deltas + segx2;

	// First segment with end_code >= cp
	sz lo = 0;
	sz hi = seg_count;
	while (lo < hi) {
		sz mid = (lo + hi) / 2;
		if (read_u16(t, ends + mid * 2)! < cp) {
			lo = mid + 1;
		} else {
			hi = mid;
		}
	}
	if (lo == seg_count) return 0;

	ushort start = read_u16(t, starts + lo * 2)!;
	if (cp < start) return 0;
	ushort delta = read_u16(t, deltas + lo * 2)!;
	ushort range_offset = read_u16(t, ranges + lo * 2)!;
	if (range_offset == 0) return (cp + delta) & 0xffff;

	sz glyph_at = ranges + lo * 2 + range_offset + (sz)(cp - start) * 2;
	ushort glyph = read_u16(t, glyph_at)!;
	if (glyph == 0) return 0;
	return ((uint)glyph + delta) & 0xffff;
}

fn uint? lookup_fmt12(char[] t, uint cp) {
	uint groups = read_u32(t, 12)!;
	sz lo = 0;
	sz hi = groups;
	while (lo < hi) {
		sz mid = (lo + hi) / 2;
		sz group = 16 + mid * 12;
		uint start = read_u32(t, group)!;
		uint end = read_u32(t, group + 4)!;
		switch {
			case cp < start: hi = mid;
			case cp > end: lo = mid + 1;
			default: return read_u32(t, group + 8)! + (cp - start);
		}
	}
	return 0;
}

fn ushort Sfnt.advance(&self, uint glyph) {
	if (glyph >= self.num_glyphs) return 0;
	sz g = glyph < self.num_hmetrics ? (sz)glyph : (sz)self.num_hmetrics - 1;
	return read_u16(self.hmtx, g * 4) ?? 0;
}

fn short Sfnt.lsb(&self, uint glyph) {
	if (glyph >= self.num_glyphs) return 0;
	if (glyph < self.num_hmetrics) return read_i16(self.hmtx, (sz)glyph * 4 + 2) ?? 0;
	return read_i16(self.hmtx, (sz)self.num_hmetrics * 4 + ((sz)glyph - self.num_hmetrics) * 2) ?? 0;
}

// Accepts the first horizontal format-0 subtable of a version-0 kern table.
// Apple's u32-versioned kern tables and other formats are silently ignored;
// kerning simply reports 0 then.
fn void Sfnt.pick_kern(&self, char[] table) {
	if ((read_u16(table, 0) ?? 1) != 0) return;
	ushort count = read_u16(table, 2) ?? 0;
	sz offset = 4;
	for (ushort i = 0; i < count; i++) {
		ushort length = read_u16(table, offset + 2) ?? 0;
		ushort coverage = read_u16(table, offset + 4) ?? 0;
		if (length < 14) return;
		if ((coverage >> 8) == 0 && (coverage & 1) == 1) {
			ushort pairs = read_u16(table, offset + 6) ?? 0;
			sz pairs_at = offset + 14;
			if (pairs_at + (sz)pairs * 6 <= table.len) {
				self.kern = table[pairs_at..];
				self.kern_pairs = pairs;
				return;
			}
		}
		offset += length;
	}
}

fn short Sfnt.kern_pair(&self, uint left, uint right) {
	if (self.kern_pairs == 0) return 0;
	uint key = (left << 16) | (right & 0xffff);
	sz lo = 0;
	sz hi = self.kern_pairs;
	while (lo < hi) {
		sz mid = (lo + hi) / 2;
		sz pair = mid * 6;
		uint found = ((uint)(read_u16(self.kern, pair) ?? 0) << 16) | (read_u16(self.kern, pair + 2) ?? 0);
		if (found == key) return read_i16(self.kern, pair + 4) ?? 0;
		if (found < key) {
			lo = mid + 1;
		} else {
			hi = mid;
		}
	}
	return 0;
}
