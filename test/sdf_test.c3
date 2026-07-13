// Synthetic-outline cases have hand-computed expectations; real-glyph
// cases assert structural invariants at 48px / spread 8.
module font::sdf_test @test;
import font;
import font::ttf;

// 100x100-unit square at scale 0.1 → 10x10 px, spread 4, pad 6:
// bitmap is 22x22, texel (ix, iy) center = (ix - 5.5, 15.5 - iy).
fn void test_sdf_square() {
	GlyphPoint[*] pts = {
		{ 0, 0, true }, { 100, 0, true }, { 100, 100, true }, { 0, 100, true },
	};
	uint[*] ends = { 4 };
	Outline square = { .points = pts[..], .contour_ends = ends[..] };
	SdfBitmap b = font::bake_outline(&square, 0.1f, 12, 4, tmem)!!;

	assert(b.width == 22 && b.height == 22);
	assert(b.bearing_x == -6 && b.bearing_y == 16);
	assert(b.advance == 12);

	// (10, 11) center = (4.5, 4.5): deep inside, saturates to 255
	assert(b.pixels[11 * 22 + 10] == 255);
	// (6, 10) center = (0.5, 5.5): 0.5px inside → 0.5 + 0.5/8 ≈ 143
	char edge = b.pixels[10 * 22 + 6];
	assert(edge >= 140 && edge <= 147);
	// (2, 10) center = (-3.5, 5.5): 3.5px outside → 0.5 - 3.5/8 ≈ 16
	char outside = b.pixels[10 * 22 + 2];
	assert(outside >= 13 && outside <= 19);
	// (0, 0) corner: ~7.8px outside → nearly clamped
	assert(b.pixels[0] < 12);
}

// Outer contour counter-clockwise, inner clockwise → nonzero winding hole.
fn void test_sdf_donut_hole() {
	GlyphPoint[*] pts = {
		{ 0, 0, true }, { 200, 0, true }, { 200, 200, true }, { 0, 200, true },
		{ 50, 50, true }, { 50, 150, true }, { 150, 150, true }, { 150, 50, true },
	};
	uint[*] ends = { 4, 8 };
	Outline donut = { .points = pts[..], .contour_ends = ends[..] };
	SdfBitmap b = font::bake_outline(&donut, 0.1f, 22, 4, tmem)!!;

	assert(b.width == 32 && b.height == 32);
	// (15, 15) center = (9.5, 10.5): inside the hole, 4.5px from the
	// inner edge → outside the shape, clamps to 0
	assert(b.pixels[15 * 32 + 15] < 5);
	// (8, 15) center = (2.5, 10.5): mid-ring, 2.5px from both edges
	char ring = b.pixels[15 * 32 + 8];
	assert(ring >= 200 && ring <= 213);
}

fn void test_sdf_glyph_a() {
	Font f = font::tload_file("test/DejaVuSans.ttf")!!;
	SdfBitmap b = f.bake_sdf(f.glyph_index('A'), 48, 8, tmem)!!;
	assert(b.width > 40 && b.width < 70);
	assert(b.height > 40 && b.height < 70);
	assert(b.advance > 32 && b.advance < 34); // 1401 * 48/2048 ≈ 32.8
	assert(b.bearing_y > 40 && b.bearing_y < 50);

	char lo = 255;
	char hi = 0;
	foreach (p : b.pixels) {
		if (p < lo) lo = p;
		if (p > hi) hi = p;
	}
	// Far corners saturate outside; strokes are thinner than the spread,
	// so the inside peaks well below 255.
	assert(lo == 0);
	assert(hi > 135 && hi < 230);
}

fn void test_sdf_glyph_o_has_hole() {
	Font f = font::tload_file("test/DejaVuSans.ttf")!!;
	SdfBitmap b = f.bake_sdf(f.glyph_index('O'), 48, 8, tmem)!!;
	// The counter is far wider than the spread: dead center reads as
	// deep outside.
	char center = b.pixels[(sz)(b.height / 2) * b.width + b.width / 2];
	assert(center < 30);
}

fn void test_sdf_composite_taller() {
	Font f = font::tload_file("test/DejaVuSans.ttf")!!;
	SdfBitmap e = f.bake_sdf(f.glyph_index('e'), 48, 8, tmem)!!;
	SdfBitmap ea = f.bake_sdf(0xe9 != 0 ? f.glyph_index(0xe9) : 0, 48, 8, tmem)!!;
	assert(ea.height > e.height); // acute accent extends above 'e'
	assert(ea.width == e.width);  // same base glyph width
	assert(ea.advance == e.advance);
}

fn void test_sdf_space_empty() {
	Font f = font::tload_file("test/DejaVuSans.ttf")!!;
	SdfBitmap b = f.bake_sdf(f.glyph_index(' '), 48, 8, tmem)!!;
	assert(b.is_empty());
	assert(b.advance > 15 && b.advance < 16); // 651 * 48/2048 ≈ 15.3
}
