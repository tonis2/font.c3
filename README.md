# font.c3

Pure C3 TrueType font loader and SDF glyph baker. No C dependencies.

Parses `.ttf` fonts (and the first font of a `.ttc` collection), resolves
glyph outlines including composites, and bakes single-channel signed
distance fields suitable for GPU text rendering at any scale from one
baked size.

## Usage

```c3
import font;

Font f = font::load_file("DejaVuSans.ttf")!;
defer f.free();

// Metrics are in font units; scale converts to pixels for an em size.
float scale = f.scale_for_px(16);
VMetrics vm = f.vmetrics();
float line_height = (vm.ascent - vm.descent + vm.line_gap) * scale;

// Layout
uint glyph = f.glyph_index('A');
HMetrics hm = f.hmetrics(glyph);        // advance, left side bearing
short kern = f.kerning(glyph, f.glyph_index('V'));
float pen_advance = (hm.advance + kern) * scale;

// SDF bake: em size 48px, spread 8px. Pixel 0.5 = outline edge,
// values above are inside, mapped over [-spread, +spread].
SdfBitmap sdf = f.bake_sdf(glyph, 48, 8)!;
defer sdf.free();
// sdf.pixels is R8, sdf.width x sdf.height, row 0 = top.
// Place at (pen_x + sdf.bearing_x, baseline_y - sdf.bearing_y).
```

A glyph baked at 48px with spread 8 renders cleanly from roughly 10px up
to ~150px display size; the spread also bounds how far distance-based
effects (outlines, glows, faux-bold) can reach.

Outlines are also available directly via `f.outline(glyph)` — resolved
points in font units with contour boundaries — if you want to rasterize
or triangulate yourself.

## Scope

Supported: TrueType outlines (`glyf`), cmap formats 4 and 12, composite
glyphs, horizontal metrics, legacy `kern` (format 0) kerning.

Not supported (by design, for now):

- CFF-flavored `.otf` (PostScript outlines) — loading fails with `UNSUPPORTED`
- GPOS kerning — fonts that only carry GPOS pairs (many modern releases,
  e.g. Inter, Roboto) simply report 0 kerning
- Variable fonts, hinting, vertical layout, shaping (ligatures, bidi,
  Arabic joining)

## Tests

```sh
c3c test
```

`test/DejaVuSans.ttf` is bundled as the test fixture (Bitstream Vera /
public-domain license, see `test/DejaVuSans-LICENSE`). Golden values in
the tests were computed from the font file with an independent parser.
The `dump` test writes SDF bitmaps of a few glyphs to `build/*.pgm` for
visual inspection.
