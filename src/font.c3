module font;
import font::ttf;
import std::io::file;

// Pure C3 TrueType font loader: glyph lookup, metrics, kerning and SDF
// glyph baking. Supports .ttf with TrueType outlines (glyf); CFF-flavored
// .otf, GPOS kerning, variable fonts and hinting are out of scope.

struct Font {
	char[] data; // owned copy of the font file
	Allocator allocator;
	ttf::Sfnt sfnt;
}

// Vertical metrics in font units; scale with Font.scale_for_px.
// descent is negative (distance below baseline).
struct VMetrics {
	short ascent;
	short descent;
	short line_gap;
}

// Horizontal metrics of one glyph in font units.
struct HMetrics {
	ushort advance;
	short lsb;
}

fn Font? load_file(String path, Allocator allocator = mem) {
	char[] file_data = file::load(allocator, path)!;
	defer alloc::free(allocator, file_data);
	return load_bytes(file_data, allocator);
}

fn Font? tload_file(String path) => load_file(path, tmem);

<* Parses `bytes` as a TrueType font. The bytes are copied; the returned
   Font owns the copy and must be released with Font.free. *>
fn Font? load_bytes(char[] bytes, Allocator allocator = mem) {
	char[] copy = alloc::new_array(allocator, char, bytes.len);
	defer catch alloc::free(allocator, copy);
	mem::copy(copy.ptr, bytes.ptr, bytes.len);
	ttf::Sfnt sfnt = ttf::parse(copy)!;
	return { .data = copy, .allocator = allocator, .sfnt = sfnt };
}

fn Font? tload_bytes(char[] bytes) => load_bytes(bytes, tmem);

fn void Font.free(&self) {
	if (self.data.len > 0 && self.allocator) {
		alloc::free(self.allocator, self.data);
		self.data = {};
	}
}

// Scale factor from font units to pixels for a given em size in pixels
// (the usual "font size" semantics).
fn float Font.scale_for_px(&self, float px) {
	return px / (float)self.sfnt.units_per_em;
}

fn ushort Font.units_per_em(&self) {
	return self.sfnt.units_per_em;
}

fn ushort Font.glyph_count(&self) {
	return self.sfnt.num_glyphs;
}

fn VMetrics Font.vmetrics(&self) {
	return {
		.ascent = self.sfnt.ascent,
		.descent = self.sfnt.descent,
		.line_gap = self.sfnt.line_gap,
	};
}

// Glyph index for a Unicode codepoint; 0 (.notdef) when unmapped.
fn uint Font.glyph_index(&self, uint codepoint) {
	return self.sfnt.glyph_index(codepoint);
}

fn HMetrics Font.hmetrics(&self, uint glyph) {
	return {
		.advance = self.sfnt.advance(glyph),
		.lsb = self.sfnt.lsb(glyph),
	};
}

// Kerning adjustment in font units for a glyph pair; 0 when the font has
// no kern table or the pair is not kerned. Note: fonts with GPOS-only
// kerning report 0.
fn short Font.kerning(&self, uint left_glyph, uint right_glyph) {
	return self.sfnt.kern_pair(left_glyph, right_glyph);
}

<* Resolved glyph outline in font units (composites are flattened into
   final coordinates). Empty for glyphs without an outline, e.g. space.
   Free with Outline.free. *>
fn ttf::Outline? Font.outline(&self, uint glyph, Allocator allocator = mem) {
	return self.sfnt.outline(glyph, allocator);
}
