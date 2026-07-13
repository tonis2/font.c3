// Outline golden values computed from DejaVuSans.ttf with an independent
// Python parser (glyph 36 'A': 11 points/2 contours, all on-curve;
// glyph 171 'é': composite of glyphs 72 + 118 offset by (139, 0)).
module font::glyf_test @test;
import font;
import font::ttf;

fn void test_outline_simple() {
	Font f = font::tload_file("test/DejaVuSans.ttf")!!;
	Outline o = f.outline(f.glyph_index('A'), tmem)!!;
	assert(o.points.len == 11);
	assert(o.contour_ends.len == 2);
	assert(o.contour_ends[0] == 3);
	assert(o.contour_ends[1] == 11);
	assert(o.points[0].x == 700 && o.points[0].y == 1294);
	assert(o.points[1].x == 426 && o.points[1].y == 551);
	assert(o.points[4].x == 815 && o.points[4].y == 1493);
	assert(o.points[10].x == 16 && o.points[10].y == 0);
	foreach (p : o.points) assert(p.on_curve); // DejaVu 'A' is pure lines
}

fn void test_outline_second_contour() {
	Font f = font::tload_file("test/DejaVuSans.ttf")!!;
	Outline o = f.outline(f.glyph_index('i'), tmem)!!;
	assert(o.points.len == 8);
	assert(o.contour_ends.len == 2);
	assert(o.contour_ends[0] == 4);
	assert(o.contour_ends[1] == 8);
	assert(o.points[4].x == 193 && o.points[4].y == 1556);
}

fn void test_outline_curves() {
	Font f = font::tload_file("test/DejaVuSans.ttf")!!;
	Outline o = f.outline(f.glyph_index('O'), tmem)!!;
	assert(o.points.len == 24);
	uint off_curve;
	foreach (p : o.points) {
		if (!p.on_curve) off_curve++;
	}
	assert(off_curve > 0); // 'O' must contain quadratic control points
}

fn void test_outline_composite() {
	Font f = font::tload_file("test/DejaVuSans.ttf")!!;
	Outline o = f.outline(f.glyph_index(0x00e9), tmem)!!; // é = e + acute
	assert(o.points.len == 32);
	assert(o.contour_ends.len == 3);
	// Acute component starts at point 28, offset by (139, 0)
	assert(o.points[28].x == 790 && o.points[28].y == 1638);
}

fn void test_outline_empty_and_invalid() {
	Font f = font::tload_file("test/DejaVuSans.ttf")!!;
	Outline space = f.outline(f.glyph_index(' '), tmem)!!;
	assert(space.is_empty());
	Outline? bad = f.outline(999999, tmem);
	assert(@catch(bad) == ttf::INVALID);
}
