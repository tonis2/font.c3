// Temporary visual-verification dump; writes SDF bitmaps as PGM to build/.
module font::dump_test @test;
import font;
import std::io;
import std::io::file;

fn void test_dump_sdf_pgm() {
	Font fo = font::tload_file("test/DejaVuSans.ttf")!!;
	uint[*] cps = { 'A', 'g', 'O', '@', 0xe9, 0x2192 };
	String[*] names = { "A", "g", "O", "at", "eacute", "arrow" };
	foreach (i, cp : cps) {
		SdfBitmap b = fo.bake_sdf(fo.glyph_index(cp), 48, 8, tmem)!!;
		File f = file::open(string::tformat("build/sdf_%s.pgm", names[i]), "wb")!!;
		f.write(string::tformat("P5\n%d %d\n255\n", b.width, b.height))!!;
		f.write(b.pixels)!!;
		f.close()!!;
	}
}
