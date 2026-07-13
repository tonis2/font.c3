// Golden values verified against DejaVuSans.ttf (v2.37, bundled) with an
// independent Python parser; see the library README for the test font license.
module font::test @test;
import font;
import font::ttf;

fn void test_load_metrics() {
	Font f = font::tload_file("test/DejaVuSans.ttf")!!;
	assert(f.units_per_em() == 2048);
	assert(f.glyph_count() == 6241);
	VMetrics vm = f.vmetrics();
	assert(vm.ascent == 1901);
	assert(vm.descent == -483);
	assert(vm.line_gap == 0);
	assert(f.sfnt.cmap_format == 12);
}

fn void test_glyph_index() {
	Font f = font::tload_file("test/DejaVuSans.ttf")!!;
	assert(f.glyph_index('A') == 36);
	assert(f.glyph_index('V') == 57);
	assert(f.glyph_index('W') == 58);
	assert(f.glyph_index('i') == 76);
	assert(f.glyph_index(' ') == 3);
	assert(f.glyph_index(0x00e9) == 171);  // é
	assert(f.glyph_index(0x2192) == 3100); // →
	assert(f.glyph_index(0x1d11e) == 0);   // 𝄞 not in DejaVu → .notdef
}

fn void test_hmetrics() {
	Font f = font::tload_file("test/DejaVuSans.ttf")!!;
	HMetrics a = f.hmetrics(f.glyph_index('A'));
	assert(a.advance == 1401);
	assert(a.lsb == 16);
	HMetrics w = f.hmetrics(f.glyph_index('W'));
	assert(w.advance == 2025);
	assert(w.lsb == 68);
	HMetrics at = f.hmetrics(f.glyph_index('@'));
	assert(at.advance == 2048);
	assert(at.lsb == 135);
	// Out-of-range glyph reports zero metrics
	assert(f.hmetrics(999999).advance == 0);
}

fn void test_kerning() {
	Font f = font::tload_file("test/DejaVuSans.ttf")!!;
	uint a = f.glyph_index('A');
	uint v = f.glyph_index('V');
	uint w = f.glyph_index('W');
	uint l = f.glyph_index('L');
	uint t = f.glyph_index('T');
	uint o = f.glyph_index('o');
	assert(f.kerning(a, v) == -131);
	assert(f.kerning(t, o) == -348);
	assert(f.kerning(w, f.glyph_index('a')) == -131);
	assert(f.kerning(l, t) == -282);
	assert(f.kerning(a, a) == 57); // positive kern pair
	assert(f.kerning(0, 0) == 0);  // unkerned pair
}

fn void test_scale() {
	Font f = font::tload_file("test/DejaVuSans.ttf")!!;
	float s = f.scale_for_px(16);
	assert(s > 0.0078 && s < 0.0079); // 16 / 2048
}

fn void test_cmap_fmt4_delta() {
	// Two segments: 'A'..'Z' mapped via idDelta -29 (0xffe3), terminal 0xffff
	char[*] sub = {
		0x00, 0x04, 0x00, 0x20, 0x00, 0x00, // format 4, length 32, lang 0
		0x00, 0x04,                         // segCountX2
		0x00, 0x00, 0x00, 0x00, 0x00, 0x00, // search params (unused)
		0x00, 0x5a, 0xff, 0xff,             // endCode
		0x00, 0x00,                         // reserved pad
		0x00, 0x41, 0xff, 0xff,             // startCode
		0xff, 0xe3, 0x00, 0x01,             // idDelta: -29, 1
		0x00, 0x00, 0x00, 0x00,             // idRangeOffset: 0, 0
	};
	assert(ttf::lookup_fmt4(sub[..], 'A')!! == 36);
	assert(ttf::lookup_fmt4(sub[..], 'Z')!! == 61);
	assert(ttf::lookup_fmt4(sub[..], '@')!! == 0);      // below first segment
	assert(ttf::lookup_fmt4(sub[..], 'a')!! == 0);      // between segments
	assert(ttf::lookup_fmt4(sub[..], 0xffff)!! == 0);   // terminal wraps to 0
	assert(ttf::lookup_fmt4(sub[..], 0x10000)!! == 0);  // beyond BMP
}

fn void test_cmap_fmt4_glyph_array() {
	// Segment '0'..'2' resolved through idRangeOffset into glyphIdArray
	char[*] sub = {
		0x00, 0x04, 0x00, 0x26, 0x00, 0x00, // format 4, length 38, lang 0
		0x00, 0x04,                         // segCountX2
		0x00, 0x00, 0x00, 0x00, 0x00, 0x00, // search params (unused)
		0x00, 0x32, 0xff, 0xff,             // endCode
		0x00, 0x00,                         // reserved pad
		0x00, 0x30, 0xff, 0xff,             // startCode
		0x00, 0x00, 0x00, 0x01,             // idDelta: 0, 1
		0x00, 0x04, 0x00, 0x00,             // idRangeOffset: 4 (→ glyphIdArray), 0
		0x00, 0x64, 0x00, 0x65, 0x00, 0x00, // glyphIdArray: 100, 101, 0
	};
	assert(ttf::lookup_fmt4(sub[..], '0')!! == 100);
	assert(ttf::lookup_fmt4(sub[..], '1')!! == 101);
	assert(ttf::lookup_fmt4(sub[..], '2')!! == 0); // missing glyph stays 0
}

fn void test_invalid_data() {
	Font? not_font = font::tload_bytes("this is not a font file at all");
	assert(@catch(not_font) == ttf::INVALID);

	char[*] otto = { 0x4f, 0x54, 0x54, 0x4f };
	Font? cff = font::tload_bytes(otto[..]);
	assert(@catch(cff) == ttf::UNSUPPORTED);

	char[*] tiny = { 0x00, 0x01 };
	Font? truncated = font::tload_bytes(tiny[..]);
	assert(@catch(truncated) == ttf::TRUNCATED);
}
